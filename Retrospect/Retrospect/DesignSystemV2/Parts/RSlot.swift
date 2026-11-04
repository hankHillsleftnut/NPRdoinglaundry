import SwiftUI

#if DEBUG
enum RSlot {
    static func identifier(_ name: String) -> String {
        name.hasPrefix("slot.") ? name : "slot.\(name)"
    }
}
#endif

extension View {
    /// Declares a layout region for snapshot measurement; Release accessibility is unchanged.
    @ViewBuilder
    func rSlot(_ name: String) -> some View {
        #if DEBUG
        accessibilityElement(children: .contain)
            .accessibilityIdentifier(RSlot.identifier(name))
        #else
        self
        #endif
    }
}
