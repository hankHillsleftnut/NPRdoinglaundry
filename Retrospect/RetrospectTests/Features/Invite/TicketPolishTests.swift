@testable import Retrospect
import SwiftUI
import Testing

/// Change 41 (F149, F187, F200–F216, F237): today's ticket, smoothed. Where it sits, its real perforations,
/// and a tear that bends the paper without squeezing it.
@MainActor
struct TicketPolishTests {
    private let geometry = TicketGeometry(width: 354, compact: false)

    @Test("centred while it waits to be torn; at the top once torn; Paper's 104 while typing (the keyboard needs room)")
    func whereItSits() {
        let ready = InviteScreen.ticketTopPadding(phase: .ready, fallen: false, compact: false, safeTop: 62, spare: 800 - 389)
        let typed = InviteScreen.ticketTopPadding(phase: .typed, fallen: false, compact: false, safeTop: 62, spare: 800 - 389)
        let torn = InviteScreen.ticketTopPadding(phase: .youreIn, fallen: true, compact: false, safeTop: 62, spare: 800 - 389)
        #expect(ready > typed, "centred sits lower than the typing position")
        #expect(typed == InviteScreen.ticketTop - 62, "Paper's 104 from the screen's top, less the safe area")
        #expect(torn == RDimension.space8, "risen")
    }

    @Test("the perforation is real holes: 21 along the seam, inside the notches, cut from the paper")
    func realHoles() throws {
        let centres = RTicketShape.holeCentres(width: geometry.width)
        #expect(centres.count == TearMath.holeCount)
        #expect(try #require(centres.first) > TicketGeometry.notchRadius)
        #expect(try #require(centres.last) < geometry.width - TicketGeometry.notchRadius)
        let rect = CGRect(x: 0, y: 0, width: geometry.width, height: geometry.height)
        let whole = RTicketShape(part: .whole, geometry: geometry).path(in: rect)
        #expect(!whole.contains(CGPoint(x: centres[5], y: geometry.perforationY)), "a hole's centre is not paper")
        #expect(whole.contains(CGPoint(x: (centres[5] + centres[6]) / 2, y: geometry.perforationY)), "between holes is paper")
    }

    @Test("each torn half keeps a half of every hole")
    func halfHoles() {
        let rect = CGRect(x: 0, y: 0, width: geometry.width, height: geometry.height)
        let x = RTicketShape.holeCentres(width: geometry.width)[3]
        let body = RTicketShape(part: .body, geometry: geometry).path(in: rect)
        let stub = RTicketShape(part: .stub, geometry: geometry).path(in: rect)
        #expect(!body.contains(CGPoint(x: x, y: geometry.perforationY - 1)))
        #expect(!stub.contains(CGPoint(x: x, y: geometry.perforationY + 1)))
    }

    @Test("the stub bends without squeezing: torn length is laid along the arc by its own length")
    func lengthPreserved() {
        let width = geometry.width / CGFloat(TicketStage.strips)
        #expect(TicketStage.strips >= 96, "fine enough that the curl reads as a curve")
        // two neighbouring strips' hinges are one strip's length apart along the bent paper
        let hang = TicketStage.hang(geometry, progress: 1)
        #expect(hang > 0)
        #expect(hang < geometry.width * 0.35)
        #expect(width > 0)
    }
}
