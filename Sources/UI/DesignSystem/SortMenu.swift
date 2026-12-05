public import SwiftUI

/// "Sort by Largest" in a glass pill with a chevron, opening the choices as a native menu.
public struct SortMenu<Option: Hashable & Identifiable & RawRepresentable & CaseIterable>: View
where Option.RawValue == String, Option.AllCases: RandomAccessCollection {
    @Binding var selection: Option
    let label: String

    public init(selection: Binding<Option>, label: String = "Sort by") {
        self._selection = selection
        self.label = label
    }

    public var body: some View {
        Menu {
            Picker(label, selection: $selection) {
                ForEach(Option.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.inline)
        } label: {
            HStack(spacing: 5) {
                Text(label).foregroundStyle(.primary.opacity(0.7))
                Text(selection.rawValue).fontWeight(.semibold)
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(.primary.opacity(0.7))
            }
            .font(.system(size: 12))
            .padding(.horizontal, 10)
            .frame(height: 26)
            .background(Pill().fill(Color.primary.opacity(0.08)))
            .overlay(Pill().strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5))
            .contentShape(Pill())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("\(label) \(selection.rawValue)")
    }
}

extension View {
    /// The thin line between rows of a list, as on the boards.
    public func rowDivider(_ shown: Bool = true) -> some View {
        overlay(alignment: .top) {
            if shown { Rectangle().fill(Color.primary.opacity(0.07)).frame(height: 0.5) }
        }
    }
}

/// Choose which items are ticked at once: the ones ticked for you, all of them, or none.
public struct SelectMenu: View {
    let recommended: () -> Void
    let all: () -> Void
    let none: () -> Void

    public init(recommended: @escaping () -> Void, all: @escaping () -> Void, none: @escaping () -> Void) {
        self.recommended = recommended
        self.all = all
        self.none = none
    }

    public var body: some View {
        Menu {
            Button("Recommended", action: recommended)
            Button("All", action: all)
            Button("None", action: none)
        } label: {
            HStack(spacing: 5) {
                Text("Select").fontWeight(.semibold)
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(.primary.opacity(0.7))
            }
            .font(.system(size: 12))
            .padding(.horizontal, 10)
            .frame(height: 26)
            .background(Pill().fill(Color.primary.opacity(0.08)))
            .overlay(Pill().strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5))
            .contentShape(Pill())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("Select")
    }
}
