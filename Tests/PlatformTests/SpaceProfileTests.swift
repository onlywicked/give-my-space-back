import Foundation
import TestSupport
import Testing

@testable import Platform

@Suite struct SpaceProfileTests {
    private let day: TimeInterval = 86_400

    @Test func aWalkSortsBytesByKindAndByLastChange() throws {
        let home = try TempDir()
        let now = Date()
        let big = String(repeating: "x", count: 64 * 1024)
        try home.write("stuff/trip.mov", big, modified: now.addingTimeInterval(-3 * day))
        try home.write("stuff/Tool.app/Contents/MacOS/tool", big, modified: now.addingTimeInterval(-400 * day))
        try home.write("stuff/Tool.app/Contents/Resources/clip.mov", big, modified: now.addingTimeInterval(-400 * day))
        try home.write("stuff/site/node_modules/a/index.js", big, modified: now.addingTimeInterval(-100 * day))
        try home.write("stuff/notes.unknownext", big, modified: now.addingTimeInterval(-900 * day))

        let (measured, profile) = Sizer.profile(home.path("stuff"), now: now, skip: { _ in false })

        #expect(
            profile.bytes(of: .videos) > 0 && profile.bytes(of: .videos) < profile.bytes(of: .apps),
            "the clip inside the app counts as the app")
        #expect(profile.bytes(of: .code) > 0, "node_modules is code and build files")
        #expect(profile.bytes(of: .other) > 0)
        #expect(profile.bytes(of: .photos) == 0)
        #expect(profile.bytes(of: .thisMonth) > 0 && profile.bytes(of: .upTo6Months) > 0)
        #expect(profile.bytes(of: .upTo2Years) > 0 && profile.bytes(of: .older) > 0)
        #expect(profile.bytes(of: .upTo12Months) == 0)
        #expect(abs((profile.newestChange ?? .distantPast).timeIntervalSince(now.addingTimeInterval(-3 * day))) < 2)
        #expect(FileKind.allCases.reduce(0) { $0 + profile.bytes(of: $1) } <= measured.bytes, "files only, never more than the whole")
    }

    @Test func profilesAddUp() {
        var a = SpaceProfile()
        a.add(100, kind: .videos, age: .older, changed: Date(timeIntervalSince1970: 10))
        var b = SpaceProfile()
        b.add(50, kind: .videos, age: .thisMonth, changed: Date(timeIntervalSince1970: 20))
        let sum = a + b
        #expect(sum.bytes(of: .videos) == 150)
        #expect(sum.bytes(of: .older) == 100 && sum.bytes(of: .thisMonth) == 50)
        #expect(sum.newestChange == Date(timeIntervalSince1970: 20))
    }
}
