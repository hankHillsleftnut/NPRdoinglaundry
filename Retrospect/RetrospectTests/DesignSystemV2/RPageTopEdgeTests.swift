@testable import Retrospect
import SwiftUI
import Testing

/// Soft Edge `pageTop` (interaction-patterns.md): the edge under a page's title or the status bar.
struct RPageTopEdgeTests {
    @Test("the page top is anchored to the screen's top, at the picked strength, over the 64 ramp (F177)")
    func geometry() {
        let style = RProgressiveBlurStyle.pageTop(top: .milk)
        #expect(style.edge == .top)
        #expect(style.anchorsToScreen)
        #expect(style.band == RDimension.blurEdgeRamp)
        #expect(RDimension.blurEdgeRamp == 64)
        #expect(style.maxRadius == RDimension.blurEdgeMaxTop, "HD edge B: 32 of blur")
        #expect(RProgressiveBlurStyle.pageTop().maxRadius == RDimension.blurTabMax, "every other page keeps the plain top")
        #expect(RProgressiveBlurStyle.pageTop(tint: RColor.backgroundUnderlay, top: .milk).maxRadius == RDimension.blurTabMax)
        #expect(style.tint?.curve == .fadeToCanvas)
    }

    @Test("it tints with the page's surface, never solid, or not at all for a wash")
    func tint() {
        let tinted = RProgressiveBlurStyle.pageTop(top: .milk)
        #expect(tinted.tint?.endOpacity == RNumber.blurEdgePeakMilk, "HD edge B: the milk at 0.82")
        #expect(tinted.tint?.end == RColor.backgroundMilk)
        #expect(tinted.milkGlass)
        // every page but the journal and the Retro Demo keeps the pre-HD top: the canvas at the bottom's strength
        let plain = RProgressiveBlurStyle.pageTop()
        #expect(plain.tint?.end == RColor.backgroundCanvas)
        #expect(plain.tint?.endOpacity == RNumber.blurEdgePeakBottom)
        #expect(!plain.milkGlass)
        #expect(plain.colourOnlyTint == nil)
        // the drawer's own surface keeps its colour and the bottom's strength (F553), asked for milk or not
        let drawer = RProgressiveBlurStyle.pageTop(tint: RColor.backgroundUnderlay, top: .milk)
        #expect(drawer.tint?.end == RColor.backgroundUnderlay)
        #expect(drawer.tint?.endOpacity == RNumber.blurEdgePeakBottom)
        #expect(!drawer.milkGlass)
        #expect(RNumber.blurEdgePeak == 0.92)
        #expect(tinted.tint?.startOpacity == 0)
        #expect(RProgressiveBlurStyle.pageTop(tint: nil).tint == nil)
    }

    @Test("it is its own edge, never swapped for the shell's tab edge")
    func notTheTabEdge() {
        let shell = RProgressiveBlurStyle.tabBarBlend
        #expect(RProgressiveBlurStyle.pageTop().inShell(shell) == RProgressiveBlurStyle.pageTop())
    }

    @Test("HD edge B: the milk wakes with the content under it and reaches 24 further once awake")
    func milkWakeAndReach() {
        #expect(REdgeAnchoredModifier.milkWake(travel: 0) == 0, "a page at rest is crisp: no hairline")
        #expect(REdgeAnchoredModifier.milkWake(travel: 16) == 0.5)
        #expect(REdgeAnchoredModifier.milkWake(travel: 400) == 1)
        #expect(REdgeAnchoredModifier.milkWake(travel: .nan) == 0)
        #expect(REdgeAnchoredModifier.milkClear(wake: 0) == RDimension.blurEdgeClearTop)
        #expect(REdgeAnchoredModifier.milkClear(wake: 1) == RDimension.blurEdgeClearTop + 24)
        #expect(RDimension.blurEdgeWakeTop == 32)
    }

    @Test("HD edge B: Reduce Transparency draws the page's own colour, not the milk")
    func milkColourOnly() {
        let style = RProgressiveBlurStyle.pageTop(top: .milk)
        #expect(style.colourOnlyTint == RColor.backgroundCanvas)
        #expect(RProgressiveBlurStyle.pageTop(tint: nil).colourOnlyTint == nil)
    }

    @Test("HD edge B: Increase Contrast draws the plain canvas top, no milk lift")
    func milkIncreasedContrast() {
        let milk = RProgressiveBlurStyle.pageTop(top: .milk)
        #expect(REdgeAnchoredModifier.drawn(milk, increasedContrast: true) == .pageTop())
        #expect(REdgeAnchoredModifier.drawn(milk, increasedContrast: false) == milk)
        #expect(REdgeAnchoredModifier.drawn(.pageTop(), increasedContrast: true) == .pageTop())
    }
}
