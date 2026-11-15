//
//  ShellSwipeTapTests.swift
//  f240: a drawer drag once answered the guess card ("that's right") by itself. The drawer and the pages move
//  under the finger 1:1, so a drag that starts on a pill keeps the finger on it, and the pill fired on the lift.
//  A touch the shell's arbiter saw move as a drag is never a tap that writes the person's data.
//
import CoreGraphics
import Foundation
import Testing
@testable import Retrospect

@MainActor
struct ShellSwipeTapTests {
    private let pill = CGPoint(x: 60, y: 600)
    private let t0 = Date(timeIntervalSinceReferenceDate: 1_000)

    @Test("a drawer drag that starts on the guess card's pill: its lift answers nothing")
    func drawerDragClaimsTheLift() {
        let arbiter = ShellSwipeArbiter()
        arbiter.tab = .journal
        #expect(arbiter.owner(start: pill, translation: CGSize(width: 40, height: 2), time: t0) == .drawer)
        #expect(arbiter.owner(start: pill, translation: CGSize(width: 180, height: 6), time: t0 + 0.2) == .drawer)
        // the lift comes a frame after the last move
        #expect(arbiter.claimsTap(at: t0 + 0.216))
        #expect(!RGuessCard.answersTap(arbiter: arbiter, at: t0 + 0.216))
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
            #expect(arbiter.owner(start: pill, translation: item.translation, time: t0) == item.owner)
            #expect(!RGuessCard.answersTap(arbiter: arbiter, at: t0 + 0.05))
        }
    }

    @Test("a plain tap (no drag ever reached the shell) answers; so does a tap well after a drag")
    func plainTapsAnswer() {
        let arbiter = ShellSwipeArbiter()
        #expect(RGuessCard.answersTap(arbiter: arbiter, at: t0))
        _ = arbiter.owner(start: pill, translation: CGSize(width: 60, height: 0), time: t0)
        #expect(RGuessCard.answersTap(arbiter: arbiter, at: t0 + 1))
    }

    @Test("outside the shell (no arbiter) a tap always answers")
    func outsideShell() {
        #expect(RGuessCard.answersTap(arbiter: nil))
    }
}
