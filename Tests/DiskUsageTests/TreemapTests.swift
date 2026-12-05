import Testing

@testable import DiskUsage

@Suite struct TreemapTests {
    @Test func tilesFillTheRectWithoutOverlap() {
        let sizes: [Double] = [127, 98, 40, 23, 22, 12, 10, 10, 10]
        let rect = TreemapRect(x: 0, y: 0, width: 648, height: 566)

        let tiles = Treemap.layout(sizes: sizes, in: rect)

        #expect(tiles.count == sizes.count)
        let area = tiles.reduce(0) { $0 + $1.width * $1.height }
        #expect(abs(area - rect.width * rect.height) < 1)
        for (index, tile) in tiles.enumerated() {
            let expected = sizes[index] / sizes.reduce(0, +) * rect.width * rect.height
            #expect(abs(tile.width * tile.height - expected) < 1, "tile \(index) area")
            #expect(
                tile.x >= -0.001 && tile.y >= -0.001 && tile.x + tile.width <= rect.width + 0.001
                    && tile.y + tile.height <= rect.height + 0.001)
        }
        for i in tiles.indices {
            for j in tiles.indices where j > i {
                let a = tiles[i]
                let b = tiles[j]
                let overlap =
                    max(0, min(a.x + a.width, b.x + b.width) - max(a.x, b.x)) * max(0, min(a.y + a.height, b.y + b.height) - max(a.y, b.y))
                #expect(overlap < 0.5, "tiles \(i) and \(j) overlap")
            }
        }
    }

    @Test func squarifiedTilesStayReasonablySquare() {
        let tiles = Treemap.layout(sizes: Array(repeating: 1, count: 16), in: TreemapRect(x: 0, y: 0, width: 400, height: 400))
        #expect(tiles.allSatisfy { max($0.width / $0.height, $0.height / $0.width) < 2.5 })
    }

    @Test func anItemWithNoSizeGetsAnEmptyTileAndNoTileIsEverNaN() {
        // Placeholders for folders still sizing take the average size, which is 0 before any folder is measured.
        for sizes in [[0.0], [0, 0, 0], [5, 0, 3], [0, 7], [1e18, 1e-9, 0, 2]] {
            let tiles = Treemap.layout(sizes: sizes, in: TreemapRect(x: 0, y: 0, width: 600, height: 400))
            #expect(tiles.count == sizes.count)
            for (size, tile) in zip(sizes, tiles) {
                #expect(!tile.x.isNaN && !tile.y.isNaN && !tile.width.isNaN && !tile.height.isNaN, "\(sizes)")
                #expect(tile.x >= 0 && tile.y >= 0 && tile.x + tile.width <= 600.001 && tile.y + tile.height <= 400.001, "\(sizes)")
                if size <= 0 { #expect(tile.width * tile.height == 0) }
            }
        }
    }
}
