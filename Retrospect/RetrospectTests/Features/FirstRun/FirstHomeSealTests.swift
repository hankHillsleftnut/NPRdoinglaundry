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

/// F332 (founder, 16 Nov): the "tell us something new" arrow starts at a small circle on the words' line, curves to
/// the left and then back down, and ends in a solid filled head; it fades while you type (F276).
@MainActor
struct FirstHomePointerTests {
    private let room = CGRect(x: 0, y: 0, width: FirstDayPointer.width, height: FirstDayPointer.height)

    @Test("it starts at the circle on the right, beside the words, and ends lower and to the left")
    func mirrored() {
        for stretch in [CGFloat(0), 1] {
            let start = RStretchArrow.start(in: room)
            let tip = RStretchArrow.tip(in: room, stretch: stretch)
            #expect(start.x > room.midX, "the circle is on the words' side")
            #expect(start.y == RStretchArrow.startY, "on the words' line")
            #expect(tip.x < start.x && tip.y > start.y)
            #expect(room.insetBy(dx: -0.5, dy: -0.5).contains(tip))
        }
    }

    @Test("it curves to the left first, then comes back down: it leaves the circle level, and arrives from above")
    func curvesLeftThenDown() {
        for stretch in [CGFloat(0), 1] {
            let start = RStretchArrow.start(in: room)
            let tip = RStretchArrow.tip(in: room, stretch: stretch)
            let pulls = RStretchArrow.pulls(in: room, stretch: stretch)
            #expect(pulls.out.y == start.y && pulls.out.x < tip.x, "leaves to the left, past the tip")
            // the head's last direction: down far more than across
            #expect(tip.y - pulls.over.y > 3 * abs(tip.x - pulls.over.x))
            // the furthest left the line goes is left of where it ends: it bows out and comes back
            let path = RStretchArrow(stretch: stretch).path(in: room)
            #expect(path.boundingRect.minX < tip.x - 1)
            #expect(path.boundingRect.minX >= room.minX - 0.5, "and stays in its room")
        }
    }

    @Test("the head is one closed, filled triangle with its point at the tip")
    func solidHead() {
        let corners = RStretchArrowHead.corners(in: room, stretch: 0)
        let tip = RStretchArrow.tip(in: room, stretch: 0)
        #expect(corners.count == 3)
        #expect(corners[0] == tip)
        #expect(corners[1].y < tip.y && corners[2].y < tip.y, "the base is above the point: it points down")
        let head = RStretchArrowHead(stretch: 0).path(in: room)
        // filled: a point inside the triangle is inside the path
        let inside = CGPoint(x: (corners[0].x + corners[1].x + corners[2].x) / 3, y: (corners[0].y + corners[1].y + corners[2].y) / 3)
        #expect(head.contains(inside))
    }

    @Test("the circle sits where the line starts")
    func circleAtTheStart() {
        let dot = RStretchArrowDot().path(in: room).boundingRect
        let start = RStretchArrow.start(in: room)
        #expect(abs(dot.midX - start.x) < 0.01 && abs(dot.midY - start.y) < 0.01)
        #expect(abs(dot.width - RStretchArrow.dot) < 0.01)
        #expect(dot.maxX <= room.maxX + 0.01)
    }

    @Test("it fades while you type")
    func hidesWhileTyping() {
        #expect(FirstDayPointer.opacity(typing: true) == 0)
        #expect(FirstDayPointer.opacity(typing: false) == 1)
        #expect(JournalPage.pointerSteps(aside: true, draft: ""))
        #expect(JournalPage.pointerSteps(aside: false, draft: "hi"))
        #expect(!JournalPage.pointerSteps(aside: false, draft: ""))
    }
}
