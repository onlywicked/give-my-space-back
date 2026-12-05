public import SwiftUI

/// One part of a storage bar.
public struct StorageSegment: Identifiable, Equatable, Sendable {
    public enum Style: Equatable, Sendable {
        case solid
        /// Diagonal stripes: space that is selected to come back.
        case hatched
    }

    public var id: String { label }
    public let label: String
    public let bytes: Int64
    public let color: Color
    public let style: Style

    public init(label: String, bytes: Int64, color: Color, style: Style = .solid) {
        self.label = label
        self.bytes = bytes
        self.color = color
        self.style = style
    }
}

/// A horizontal bar split by what uses the disk, as on the Glass boards: parts edge to edge with a dark hairline between
/// them, free space the empty end.
public struct StorageBar: View {
    let segments: [StorageSegment]
    let total: Int64
    let height: CGFloat

    public init(segments: [StorageSegment], total: Int64, height: CGFloat = 22) {
        self.segments = segments
        self.total = total
        self.height = height
    }

    public var body: some View {
        GeometryReader { proxy in
            HStack(spacing: 0) {
                ForEach(segments) { segment in
                    fill(for: segment)
                        .overlay(alignment: .trailing) { Color.black.opacity(0.35).frame(width: 1) }
                        .frame(width: total > 0 ? proxy.size.width * CGFloat(segment.bytes) / CGFloat(total) : 0)
                }
                Spacer(minLength: 0)
            }
        }
        .frame(height: height)
        .background(Palette.storageTrack)
        .clipShape(RoundedRectangle(cornerRadius: min(7, height / 2), style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(segments.map { "\($0.label) \(Format.bytes($0.bytes))" }.joined(separator: ", "))
    }

    @ViewBuilder
    private func fill(for segment: StorageSegment) -> some View {
        switch segment.style {
        case .solid: segment.color
        case .hatched: Stripes(color: segment.color)
        }
    }
}

/// The key under a storage bar: a dot, the name and, unless the sizes are shown elsewhere, the size of each part,
/// wrapping like a line of text.
public struct StorageLegend: View {
    let items: [StorageSegment]
    let free: Int64?
    let showsSizes: Bool

    public init(items: [StorageSegment], free: Int64?, showsSizes: Bool = true) {
        self.items = items
        self.free = free
        self.showsSizes = showsSizes
    }

    public var body: some View {
        FlowLayout(horizontalSpacing: 16, verticalSpacing: 6) {
            ForEach(items) { item in
                entry(item.label, bytes: item.bytes) {
                    if item.style == .hatched { Stripes(color: item.color) } else { item.color }
                }
            }
            if let free {
                entry("Free", bytes: free) {
                    Palette.storageTrack.overlay(Circle().strokeBorder(Color.primary.opacity(0.3), lineWidth: 0.5))
                }
            }
        }
        .font(.system(size: 12))
    }

    private func entry(_ label: String, bytes: Int64, @ViewBuilder swatch: () -> some View) -> some View {
        HStack(spacing: 6) {
            swatch().frame(width: 9, height: 9).clipShape(Circle())
            Text(label).foregroundStyle(.primary.opacity(0.7))
            if showsSizes { Text(Format.bytes(bytes)).foregroundStyle(.secondary).monospacedDigit() }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Lays its children out left to right, starting a new line when the next one does not fit.
public struct FlowLayout: Layout {
    let horizontalSpacing: CGFloat
    let verticalSpacing: CGFloat

    public init(horizontalSpacing: CGFloat, verticalSpacing: CGFloat) {
        self.horizontalSpacing = horizontalSpacing
        self.verticalSpacing = verticalSpacing
    }

    public func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let frames = place(subviews, width: proposal.width ?? .infinity)
        return CGSize(
            width: proposal.width ?? frames.map(\.maxX).max() ?? 0, height: frames.map(\.maxY).max() ?? 0)
    }

    public func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (subview, frame) in zip(subviews, place(subviews, width: bounds.width)) {
            subview.place(
                at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: ProposedViewSize(frame.size))
        }
    }

    private func place(_ subviews: Subviews, width: CGFloat) -> [CGRect] {
        var frames: [CGRect] = []
        var origin = CGPoint.zero
        var lineHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if origin.x > 0 && origin.x + size.width > width {
                origin = CGPoint(x: 0, y: origin.y + lineHeight + verticalSpacing)
                lineHeight = 0
            }
            frames.append(CGRect(origin: origin, size: size))
            origin.x += size.width + horizontalSpacing
            lineHeight = max(lineHeight, size.height)
        }
        return frames
    }
}

/// Diagonal stripes in two shades of one color.
public struct Stripes: View {
    let color: Color

    public init(color: Color) { self.color = color }

    public var body: some View {
        Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(color))
            var x: CGFloat = -size.height
            while x < size.width {
                var path = Path()
                path.move(to: CGPoint(x: x, y: size.height))
                path.addLine(to: CGPoint(x: x + size.height, y: 0))
                path.addLine(to: CGPoint(x: x + size.height + 5, y: 0))
                path.addLine(to: CGPoint(x: x + 5, y: size.height))
                path.closeSubpath()
                context.fill(path, with: .color(.white.opacity(0.22)))
                x += 11
            }
        }
    }
}
