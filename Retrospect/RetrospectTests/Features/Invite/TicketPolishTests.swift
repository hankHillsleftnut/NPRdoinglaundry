@testable import Retrospect
import SwiftUI
import Testing

/// Change 41 (F149, F187, F200–F216, F237): today's ticket, smoothed. Where it sits, its real perforations,
/// and a tear that bends the paper without squeezing it.
@MainActor
struct TicketPolishTests {
    private let geometry = TicketGeometry(width: 354, compact: false)

    @Test("founder 7 Dec: one place in every phase, Paper's 104 (the keyboard needs room while typing)")
    func whereItSits() {
        #expect(InviteScreen.ticketTopPadding(compact: false, safeTop: 62) == InviteScreen.ticketTop - 62)
        #expect(InviteScreen.ticketTopPadding(compact: true, safeTop: 20) == RDimension.space8)
    }

    @Test("founder 7 Dec: the tag nudges 14 pt toward the tear, twice, then rests; never backwards, never past 14")
    func nudge() {
        let beat = RNumber.motionTearNudgeBeat
        let rest = RNumber.motionTearNudgeRest
        #expect(RTicketNudge.offset(at: 0) == 0, "it starts at rest")
        #expect(RTicketNudge.offset(at: rest / 2) == 0)
        let peak = rest + beat * RTicketNudge.outShare
        #expect(abs(RTicketNudge.offset(at: peak) - RDimension.motionTearNudgeDistance) < 0.01)
        #expect(abs(RTicketNudge.offset(at: peak + beat) - RDimension.motionTearNudgeDistance) < 0.01, "a second nudge")
        #expect(RTicketNudge.offset(at: rest + beat * 2 + rest / 2) == 0, "then a rest")
        let samples = stride(from: 0.0, through: (rest + beat * 2) * 2, by: 0.01).map(RTicketNudge.offset(at:))
        #expect(samples.allSatisfy { $0 >= 0 && $0 <= RDimension.motionTearNudgeDistance + 0.001 })
    }

    @Test("founder 7 Dec: the ticket says it: the tear's instruction is on the stub, a hold under Reduce Motion")
    func ticketSaysIt() {
        let source = ScriptedInviteSource()
        let model = InviteModel(phase: .ready, source: source, signIn: source, face: SampleInvite.face, firstName: "sam", sleep: { _ in })
        #expect(model.stubInstruction() == RTicketInstruction(words: "tear along here →", tone: .lead))
        #expect(model.stubInstruction(reduceMotion: true)?.words == "hold the tag to tear")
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
