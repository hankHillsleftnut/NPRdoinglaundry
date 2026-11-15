@testable import Retrospect
import SwiftUI
import Testing

/// Change 50 (F155, F231): first home's welcome card gets the lit-blue seal, a dotted stretchy arrow points
/// to the journal box ("tell us something new"), and the first episode's card is no longer clipped.
@MainActor
struct FirstHomeSealTests {
    @Test("the pointer says what the box is for")
    func pointerLine() {
        #expect(FirstDay.pointerLine == "tell us something new")
    }

    @Test("the seal's scalloped edge stays inside its frame and follows an inset")
    func sealShape() {
        let rect = CGRect(x: 0, y: 0, width: 48, height: 48)
        let outer = RSealShape().path(in: rect).boundingRect
        let inner = RSealShape().inset(by: 4).path(in: rect).boundingRect
        #expect(rect.insetBy(dx: -0.5, dy: -0.5).contains(outer))
        #expect(inner.width < outer.width - 7)
    }

    @Test("the arrow reaches further as it stretches")
    func arrowStretch() {
        let rect = CGRect(x: 0, y: 0, width: 40, height: 84)
        let rest = RStretchArrow(stretch: 0).path(in: rect).boundingRect
        let reach = RStretchArrow(stretch: 1).path(in: rect).boundingRect
        #expect(reach.maxY > rest.maxY + 15)
        #expect(reach.maxY <= rect.maxY + 0.5)
    }

    @Test("the first episode's card keeps room for its shadow and draws above the thread")
    func briefNotClipped() {
        #expect(JournalPage.briefBottomPadding == RDimension.space3)
        #expect(JournalPage.briefLayer > 0)
    }
}
