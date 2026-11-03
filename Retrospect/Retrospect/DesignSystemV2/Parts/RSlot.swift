import SwiftUI

#if DEBUG
enum RSlot {
    static func identifier(_ name: String) -> String {
        name.hasPrefix("slot.") ? name : "slot.\(name)"
    }
}
#endif

extension View {
    /// Exposes the shared loading/content frame to snapshot capture in Debug only.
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
