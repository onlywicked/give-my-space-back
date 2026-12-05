import AppKit
import SwiftUI
import Testing

@testable import DesignSystem

@MainActor @Suite struct BoardCheckboxTests {
    private func width(_ view: some View) -> CGFloat {
        NSHostingView(rootView: view).fittingSize.width
    }

    @Test func showsItsLabelNextToTheBox() {
        let labelled = width(Toggle("Repair home folder permissions", isOn: .constant(false)).toggleStyle(.boardCheckbox))
        #expect(labelled > 100)
    }

    @Test func boxOnlyStyleDrawsJustTheBox() {
        let bare = width(Toggle("Hidden", isOn: .constant(true)).toggleStyle(.boardCheckboxBoxOnly))
        #expect(bare == 15)
    }
}
