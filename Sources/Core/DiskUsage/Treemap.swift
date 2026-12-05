public struct TreemapRect: Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
}

/// Squarified treemap (Bruls, Huizing, van Wijk): tiles in the same order as the sizes, as square as possible.
public enum Treemap {
    /// One tile per size, in order. A size of 0 or less, or one that is not a number, gets an empty tile; every tile
    /// stays inside `rect`, however far apart the sizes are.
    public static func layout(sizes: [Double], in rect: TreemapRect) -> [TreemapRect] {
        let empty = TreemapRect(x: rect.x, y: rect.y, width: 0, height: 0)
        let shown = sizes.indices.filter { sizes[$0] > 0 && sizes[$0].isFinite }
        var tiles = Array(repeating: empty, count: sizes.count)
        for (index, tile) in zip(shown, squarify(shown.map { sizes[$0] }, in: rect)) { tiles[index] = clamped(tile, to: rect) }
        return tiles
    }

    private static func clamped(_ tile: TreemapRect, to rect: TreemapRect) -> TreemapRect {
        guard tile.x.isFinite, tile.y.isFinite, tile.width.isFinite, tile.height.isFinite else {
            return TreemapRect(x: rect.x, y: rect.y, width: 0, height: 0)
        }
        let x = min(max(tile.x, rect.x), rect.x + rect.width)
        let y = min(max(tile.y, rect.y), rect.y + rect.height)
        return TreemapRect(
            x: x, y: y, width: max(0, min(tile.x + tile.width, rect.x + rect.width) - x),
            height: max(0, min(tile.y + tile.height, rect.y + rect.height) - y))
    }

    private static func squarify(_ sizes: [Double], in rect: TreemapRect) -> [TreemapRect] {
        let total = sizes.reduce(0, +)
        guard total > 0, rect.width > 0, rect.height > 0 else {
            return sizes.map { _ in TreemapRect(x: rect.x, y: rect.y, width: 0, height: 0) }
        }
        let scale = rect.width * rect.height / total
        let areas = sizes.map { $0 * scale }
        var result: [TreemapRect] = []
        var remaining = rect
        var index = 0
        while index < areas.count {
            let side = min(remaining.width, remaining.height)
            var row = [areas[index]]
            var next = index + 1
            while next < areas.count, worst(row + [areas[next]], side: side) <= worst(row, side: side) {
                row.append(areas[next])
                next += 1
            }
            let rowArea = row.reduce(0, +)
            if remaining.width >= remaining.height {
                // A column on the left.
                let width = rowArea / remaining.height
                var y = remaining.y
                for area in row {
                    let height = area / width
                    result.append(TreemapRect(x: remaining.x, y: y, width: width, height: height))
                    y += height
                }
                remaining = TreemapRect(x: remaining.x + width, y: remaining.y, width: remaining.width - width, height: remaining.height)
            } else {
                // A row on top.
                let height = rowArea / remaining.width
                var x = remaining.x
                for area in row {
                    let width = area / height
                    result.append(TreemapRect(x: x, y: remaining.y, width: width, height: height))
                    x += width
                }
                remaining = TreemapRect(x: remaining.x, y: remaining.y + height, width: remaining.width, height: remaining.height - height)
            }
            index = next
        }
        return result
    }

    private static func worst(_ row: [Double], side: Double) -> Double {
        let sum = row.reduce(0, +)
        guard let largest = row.max(), let smallest = row.min(), sum > 0, smallest > 0 else { return .infinity }
        let s2 = side * side
        let sum2 = sum * sum
        return max(s2 * largest / sum2, sum2 / (s2 * smallest))
    }
}
