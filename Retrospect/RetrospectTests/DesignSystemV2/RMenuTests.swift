import CoreGraphics
@testable import Retrospect
import Testing

/// C20: the menu grows out of its source and never off the screen; a finger over the rows maps
/// to one row.
struct RMenuTests {
    @Test("the menu grows toward leading when the source is within its width of the trailing edge")
    func growsTowardLeading() {
        #expect(RMenuPlacement.growsTowardLeading(sourceMinX: 300, containerWidth: 390, menuWidth: 196))
        #expect(!RMenuPlacement.growsTowardLeading(sourceMinX: 24, containerWidth: 390, menuWidth: 196))
    }

    @Test("the panel ends at the source's trailing edge when it grows toward leading")
    func xTowardLeading() {
        let source = CGRect(x: 250, y: 100, width: 100, height: 44)
        #expect(abs(RMenuPlacement.x(source: source, containerWidth: 390, menuWidth: 196) - (350 - 196)) < 0.001)
    }

    @Test("the panel starts at the source's leading edge when it fits, and never passes the margins")
    func xInsideMargins() {
        let source = CGRect(x: 24, y: 100, width: 100, height: 44)
        #expect(abs(RMenuPlacement.x(source: source, containerWidth: 390, menuWidth: 196) - (24)) < 0.001)
        let wide = CGRect(x: 0, y: 100, width: 100, height: 44)
        #expect(abs(RMenuPlacement.x(source: wide, containerWidth: 390, menuWidth: 196) - (RDimension.spaceScreenMargin)) < 0.001)
    }

    @Test("F316: a short bubble on your side carries its menu under itself, ending at its trailing edge, not at the column's far edge")
    func menuHangsFromTheBubble() {
        // 17 Pro: the column runs 24...378; a short bubble hugs its words at the trailing side
        let bubble = CGRect(x: 258, y: 300, width: 120, height: 46)
        let x = RMenuPlacement.x(source: bubble, containerWidth: 402, menuWidth: 196)
        #expect(abs(x + 196 - bubble.maxX) < 0.001)
        // the row the menu used to hang from is the whole column: the menu opened at the leading margin, far from the bubble
        let row = CGRect(x: 24, y: 300, width: 354, height: 46)
        #expect(abs(RMenuPlacement.x(source: row, containerWidth: 402, menuWidth: 196) - 24) < 0.001)
        // a wide bubble: the menu starts at the bubble's own leading edge, still under it
        let wide = CGRect(x: 98, y: 300, width: 280, height: 90)
        #expect(abs(RMenuPlacement.x(source: wide, containerWidth: 402, menuWidth: 196) - wide.minX) < 0.001)
    }

    @Test("the panel sits 4 below the source, or above it when it wouldn't fit below")
    func yBelowOrAbove() {
        let source = CGRect(x: 24, y: 100, width: 100, height: 44)
        #expect(abs(RMenuPlacement.y(source: source, containerHeight: 800, menuHeight: 100) - (144 + RDimension.space1)) < 0.001)
        let low = CGRect(x: 24, y: 700, width: 100, height: 44)
        #expect(abs(RMenuPlacement.y(source: low, containerHeight: 800, menuHeight: 100) - (700 - RDimension.space1 - 100)) < 0.001)
    }

    @Test("the width hugs the rows between 196 and layout.popoverMax, and fills the margins at accessibility sizes")
    func width() {
        #expect(abs(RMenuPlacement.width(hugging: 150, containerWidth: 390, accessibilitySize: false) - (RMenuPlacement.minWidth)) < 0.001)
        #expect(abs(RMenuPlacement.width(hugging: 220, containerWidth: 390, accessibilitySize: false) - (220)) < 0.001)
        #expect(abs(RMenuPlacement.width(hugging: 600, containerWidth: 390, accessibilitySize: false) - (RDimension.layoutPopoverMax)) < 0.001)
        #expect(abs(RMenuPlacement.width(hugging: 150, containerWidth: 390, accessibilitySize: true) - (390 - 2 * RDimension.spaceScreenMargin)) < 0.001)
    }

    @Test("a finger over the rows maps to one row, and to none outside them")
    func rowUnderFinger() {
        #expect(RMenuPlacement.row(at: 10, rowHeight: 50, count: 3) == 0)
        #expect(RMenuPlacement.row(at: 149, rowHeight: 50, count: 3) == 2)
        #expect(RMenuPlacement.row(at: 150, rowHeight: 50, count: 3) == nil)
        #expect(RMenuPlacement.row(at: -1, rowHeight: 50, count: 3) == nil)
    }

    @Test("the message menu's pill is concentric with its panel")
    func concentric() {
        #expect(abs(RMenuKind.message.pillRadius - (RDimension.radiusCard - RDimension.space1)) < 0.001)
        #expect(abs(RMenuKind.title.pillRadius - (RDimension.radiusPopover - RDimension.space1)) < 0.001)
    }
}
