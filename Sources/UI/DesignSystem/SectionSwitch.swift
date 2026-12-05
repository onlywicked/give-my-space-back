public import SwiftUI

/// Two or three sections of one tab, as on the boards: a glass capsule whose soft pill slides to the chosen section,
/// with an optional count beside a section's name.
public struct SectionSwitch<Section: Hashable>: View {
    let sections: [Section]
    @Binding var selection: Section
    let title: (Section) -> String
    let count: (Section) -> Int?
    @Namespace private var pill

    public init(
        _ sections: [Section],
        selection: Binding<Section>,
        title: @escaping (Section) -> String,
        count: @escaping (Section) -> Int? = { _ in nil }
    ) {
        self.sections = sections
        self._selection = selection
        self.title = title
        self.count = count
    }

    public var body: some View {
        HStack(spacing: 0) {
            ForEach(sections, id: \.self) { section in
                let selected = section == selection
                Button {
                    withAnimation(.smooth(duration: 0.3)) { selection = section }
                } label: {
                    HStack(spacing: 6) {
                        // The bold width is kept for every label, so names do not move as the pill slides.
                        Text(title(section)).font(.system(size: 12, weight: .semibold)).hidden()
                            .overlay {
                                Text(title(section))
                                    .font(.system(size: 12, weight: selected ? .semibold : .regular))
                                    .foregroundStyle(.primary.opacity(selected ? 1 : 0.82))
                                    .fixedSize()
                            }
                        if let count = count(section), count > 0 {
                            Text("\(count)")
                                .font(.system(size: 11, weight: .semibold))
                                .monospacedDigit()
                                .padding(.horizontal, 6)
                                .frame(minWidth: 18, minHeight: 18)
                                .background(Capsule().fill(Color.primary.opacity(0.14)))
                        }
                    }
                    .padding(.horizontal, 14)
                    .frame(height: 26)
                    .background {
                        if selected { Capsule().fill(Color.primary.opacity(0.18)).matchedGeometryEffect(id: "pill", in: pill) }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(title(section))
                .accessibilityAddTraits(selected ? [.isSelected] : [])
            }
        }
        .padding(2)
        .background(Pill().fill(Color.primary.opacity(0.07)))
        .overlay(Pill().strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5))
        .fixedSize()
    }
}
