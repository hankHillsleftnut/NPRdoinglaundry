@testable import Retrospect
import SwiftUI
import Testing

/// Soft Edge `pageTop` (interaction-patterns.md): the status-bar edge reuses the journal top's band and blur.
struct RPageTopEdgeTests {
    @Test("the page top is a top edge with the journal top's band and blur")
    func geometry() {
        let style = RProgressiveBlurStyle.pageTop()
        #expect(style.edge == .top)
        #expect(style.band == RDimension.blurJournalTopBand)
        #expect(style.maxRadius == RDimension.blurJournalTopMax)
    }

    @Test("it tints with the page's surface, ending fully opaque, or not at all for a wash")
    func tint() {
        let tinted = RProgressiveBlurStyle.pageTop()
        #expect(tinted.tint?.endOpacity == 1)
        #expect(tinted.tint?.startOpacity == 0)
        #expect(RProgressiveBlurStyle.pageTop(tint: nil).tint == nil)
    }

    @Test("it is its own edge, never swapped for the shell's tab edge")
    func notTheTabEdge() {
        let shell = RProgressiveBlurStyle.tabBarBlend
        #expect(RProgressiveBlurStyle.pageTop().inShell(shell) == RProgressiveBlurStyle.pageTop())
    }
}
