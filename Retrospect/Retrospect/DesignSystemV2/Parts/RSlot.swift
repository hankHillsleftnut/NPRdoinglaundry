import SwiftUI

#if DEBUG
enum RSlot {
    static func identifier(_ name: String) -> String {
        name.hasPrefix("slot.") ? name : "slot.\(name)"
    }

    static func visibleFrame(_ frame: CGRect, viewport: CGRect?) -> CGRect {
        guard let viewport else { return frame }
        let visible = frame.intersection(viewport)
        return visible.isNull ? .zero : visible
    }
}
#endif

extension View {
    /// Measures the visible portion of a slot without changing layout or its Release tree.
    @ViewBuilder
    func rSlot(_ name: String) -> some View {
        #if DEBUG
        overlay {
            GeometryReader { geometry in
                let visible = RSlot.visibleFrame(
                    CGRect(origin: .zero, size: geometry.size),
                    viewport: geometry.bounds(of: .scrollView)
                )
                Color.clear
                    .frame(width: visible.width, height: visible.height)
                    .offset(x: visible.minX, y: visible.minY)
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel(name)
                    .accessibilityIdentifier(RSlot.identifier(name))
            }
            .allowsHitTesting(false)
        }
        #else
        self
        #endif
    }
}
