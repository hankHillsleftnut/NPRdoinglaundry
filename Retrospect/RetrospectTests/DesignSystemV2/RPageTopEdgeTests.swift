@testable import Retrospect
import SwiftUI
import Testing

/// Soft Edge `pageTop` (interaction-patterns.md): the edge under a page's title or the status bar.
struct RPageTopEdgeTests {
    @Test("the page top is anchored to the screen's top, at the picked strength, over the 64 ramp (F177)")
    func geometry() {
        let style = RProgressiveBlurStyle.pageTop()
        #expect(style.edge == .top)
        #expect(style.anchorsToScreen)
        #expect(style.band == RDimension.blurEdgeRamp)
        #expect(RDimension.blurEdgeRamp == 64)
        #expect(style.maxRadius == RDimension.blurTabMax)
        #expect(style.tint?.curve == .fadeToCanvas)
    }

    @Test("it tints with the page's surface, never solid, or not at all for a wash")
    func tint() {
        let tinted = RProgressiveBlurStyle.pageTop()
        #expect(tinted.tint?.endOpacity == RNumber.blurEdgePeakBottom, "F553: as soft as the bottom")
        #expect(RNumber.blurEdgePeak == 0.92)
        #expect(tinted.tint?.startOpacity == 0)
        #expect(RProgressiveBlurStyle.pageTop(tint: nil).tint == nil)
    }

    @Test("it is its own edge, never swapped for the shell's tab edge")
    func notTheTabEdge() {
        let shell = RProgressiveBlurStyle.tabBarBlend
        #expect(RProgressiveBlurStyle.pageTop().inShell(shell) == RProgressiveBlurStyle.pageTop())
    }
}
