//
//  ShellSwipeTapTests.swift
//  f240: a drawer drag once answered the guess card ("that's right") by itself. The drawer and the pages move
//  under the finger 1:1, so a drag that starts on a pill keeps the finger on it, and the pill fired on the lift.
//  A touch the shell's arbiter saw move as a drag is never a tap that writes the person's data.
//
import CoreGraphics
import Foundation
@testable import Retrospect
import Testing

@MainActor
struct ShellSwipeTapTests {
    private let pill = CGPoint(x: 60, y: 600)

    @Test("a drawer drag that starts on the guess card's pill: its lift answers nothing")
    func drawerDragClaimsTheLift() {
        let arbiter = ShellSwipeArbiter()
        arbiter.tab = .journal
        let touch = arbiter.beginTouch()
        #expect(arbiter.owner(start: pill, translation: CGSize(width: 40, height: 2)) == .drawer)
        #expect(arbiter.owner(start: pill, translation: CGSize(width: 180, height: 6)) == .drawer)
        arbiter.endTouch(touch)
        #expect(arbiter.claimsTap())
        #expect(!RGuessCard.answersTap(arbiter: arbiter))
    }

    @Test("closing the open drawer, the tab swipe and a scroll all claim their lift")
    func everyOwnerClaims() {
        struct Case {
            let tab: RTab
            let open: Bool
            let translation: CGSize
            let owner: ShellSwipeOwner
        }
        let cases = [
            Case(tab: .journal, open: true, translation: CGSize(width: -120, height: 4), owner: .drawer),
            Case(tab: .goals, open: false, translation: CGSize(width: -120, height: 4), owner: .pages),
            Case(tab: .journal, open: false, translation: CGSize(width: 4, height: 90), owner: .nobody),
        ]
        for item in cases {
            let arbiter = ShellSwipeArbiter()
            arbiter.tab = item.tab
            arbiter.drawerOpen = item.open
            _ = arbiter.beginTouch()
            #expect(arbiter.owner(start: pill, translation: item.translation) == item.owner)
            #expect(!RGuessCard.answersTap(arbiter: arbiter))
        }
    }

    @Test("an arbitrary pause and direction reversal never change the touch's owner or turn its lift into a tap")
    func pausedDragKeepsItsOwner() async throws {
        let arbiter = ShellSwipeArbiter()
        let touch = arbiter.beginTouch()
        #expect(arbiter.owner(start: pill, translation: CGSize(width: 60, height: 0)) == .drawer)
        try await Task.sleep(for: .milliseconds(300))
        #expect(arbiter.owner(start: pill, translation: CGSize(width: -60, height: 0)) == .drawer)
        try await Task.sleep(for: .milliseconds(300))
        arbiter.endTouch(touch)
        #expect(!RGuessCard.answersTap(arbiter: arbiter))
    }

    @Test("a genuinely new tap immediately after a drag answers, even at the same point")
    func plainTapsAnswer() {
        let arbiter = ShellSwipeArbiter()
        let drag = arbiter.beginTouch()
        #expect(RGuessCard.answersTap(arbiter: arbiter))
        _ = arbiter.owner(start: pill, translation: CGSize(width: 60, height: 0))
        arbiter.endTouch(drag)
        #expect(!RGuessCard.answersTap(arbiter: arbiter))
        let tap = arbiter.beginTouch()
        #expect(RGuessCard.answersTap(arbiter: arbiter))
        arbiter.endTouch(tap)
        #expect(RGuessCard.answersTap(arbiter: arbiter))
    }

    @Test("a new drag at the same point gets a fresh owner, and an old cancellation cannot end it")
    func nextTouchArbitratesAgain() {
        let arbiter = ShellSwipeArbiter()
        let first = arbiter.beginTouch()
        #expect(arbiter.owner(start: pill, translation: CGSize(width: 60, height: 0)) == .drawer)
        arbiter.endTouch(first)
        let next = arbiter.beginTouch()
        #expect(next != first)
        #expect(arbiter.owner(start: pill, translation: CGSize(width: -60, height: 0)) == .pages)
        arbiter.endTouch(first)
        #expect(arbiter.isTouching)
        arbiter.endTouch(next)
        #expect(!arbiter.isTouching)
    }

    @Test("outside the shell (no arbiter) a tap always answers")
    func outsideShell() {
        #expect(RGuessCard.answersTap(arbiter: nil))
    }
}
