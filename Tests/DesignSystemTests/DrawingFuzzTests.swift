import DiskUsage
import Foundation
import TestSupport
import Testing

@testable import DesignSystem

/// The map's layout and the size and date lines never crash or draw outside their space, whatever they are given.
@Suite struct DrawingFuzzTests {
    @Test func theMapLaysOutAnySizesInsideItsSpace() {
        var fuzz = Fuzz(seed: 29)
        let odd: [Double] = [0, 1, 1e-9, 1e18, Double.greatestFiniteMagnitude / 1e10]
        for round in 0..<Fuzz.rounds * 10 {
            let sizes = (0..<fuzz.int(0..<40)).map { _ in fuzz.bool() ? fuzz.pick(odd) : Double(fuzz.int(0..<1_000_000_000)) }
            let width = Double(fuzz.pick([0, 1, 37, 600, 1_200]))
            let height = Double(fuzz.pick([0, 1, 41, 400, 900]))
            let tiles = Treemap.layout(sizes: sizes, in: TreemapRect(x: 0, y: 0, width: width, height: height))
            #expect(tiles.count == sizes.count, "round \(round): one tile per size")
            for tile in tiles where width > 0 && height > 0 {
                #expect(!tile.x.isNaN && !tile.y.isNaN && !tile.width.isNaN && !tile.height.isNaN, "round \(round): \(sizes)")
                #expect(
                    tile.x >= -0.5 && tile.y >= -0.5 && tile.x + tile.width <= width + 0.5 && tile.y + tile.height <= height + 0.5,
                    "round \(round): \(tile) outside \(width)x\(height)")
            }
        }
    }

    @Test func sizesAndDatesAreWrittenForAnyValue() {
        var fuzz = Fuzz(seed: 31)
        for _ in 0..<Fuzz.rounds * 10 {
            let value = fuzz.pick([Int64.min, -1, 0, 1, 999, 1_000, 1_000_000_000, Int64.max, Int64(fuzz.int(0..<Int.max))])
            #expect(!Format.bytes(value).isEmpty)
            _ = Format.relative(Date(timeIntervalSinceNow: Double(fuzz.int(-400_000_000..<400_000_000))))
        }
    }
}
