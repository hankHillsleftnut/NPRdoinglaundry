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

    // MARK: F311: a tap is a tap, for every button under the shell

    private let tile = CGPoint(x: 200, y: 300)

    @Test("F311 a tap on an episode tile: no drag reaches the shell, so the tile opens and stays pressed")
    func tapOpens() {
        let arbiter = ShellSwipeArbiter()
        arbiter.tab = .podcasts
        let touch = arbiter.beginTouch()
        #expect(!arbiter.claim.taken)
        #expect(RTap.fires(arbiter: arbiter))
        arbiter.endTouch(touch)
        #expect(RTap.fires(arbiter: arbiter))
    }

    @Test("F311 a sideways drag past the slop that starts on a tile: the pages take it, the press relaxes, the lift opens nothing")
    func swipeFromTileNeverOpens() {
        let arbiter = ShellSwipeArbiter()
        arbiter.tab = .podcasts
        let touch = arbiter.beginTouch()
        #expect(arbiter.owner(start: tile, translation: CGSize(width: -12, height: 1)) == .pages)
        #expect(arbiter.claim.taken, "the pressed look relaxes as the swipe begins")
        #expect(!RTap.fires(arbiter: arbiter))
        #expect(arbiter.owner(start: tile, translation: CGSize(width: -220, height: 4)) == .pages)
        // the button's action runs at the lift, before the shell hears the touch ended, and just after it
        #expect(!RTap.fires(arbiter: arbiter))
        arbiter.endTouch(touch, at: 100)
        #expect(arbiter.claimsTap(at: 100))
        #expect(arbiter.claimsTap(at: 100.1))
    }

    @Test("F311 a drag that goes out past the slop and comes back to where it started is still not a tap")
    func dragThatReturnsNeverOpens() {
        let arbiter = ShellSwipeArbiter()
        arbiter.tab = .podcasts
        let touch = arbiter.beginTouch()
        #expect(arbiter.owner(start: tile, translation: CGSize(width: -60, height: 0)) == .pages)
        #expect(arbiter.owner(start: tile, translation: CGSize(width: 0, height: 0)) == .pages)
        #expect(!RTap.fires(arbiter: arbiter))
        arbiter.endTouch(touch, at: 100)
        #expect(arbiter.claimsTap(at: 100))
    }

    @Test("F311 a scroll that starts on a tile claims its lift too, on every tab")
    func scrollNeverOpens() {
        for tab in RTab.allCases {
            let arbiter = ShellSwipeArbiter()
            arbiter.tab = tab
            _ = arbiter.beginTouch()
            #expect(arbiter.owner(start: tile, translation: CGSize(width: 2, height: 40)) == .nobody)
            #expect(!RTap.fires(arbiter: arbiter))
        }
    }

    @Test("F311 a drag's claim ends half a second after its lift, so a sheet's buttons are never held by an old drag")
    func claimEndsAfterTheLift() {
        let arbiter = ShellSwipeArbiter()
        let touch = arbiter.beginTouch()
        _ = arbiter.owner(start: tile, translation: CGSize(width: -80, height: 0))
        #expect(arbiter.claimsTap(at: 5000), "held for as long as the finger is down")
        arbiter.endTouch(touch, at: 100)
        #expect(!arbiter.claim.taken, "the pressed look is free again at the lift")
        #expect(arbiter.claimsTap(at: 100 + ShellSwipeArbiter.claimHold - 0.01))
        #expect(!arbiter.claimsTap(at: 100 + ShellSwipeArbiter.claimHold))
    }

    @Test("F311 the next touch starts unclaimed: its press shows and its tap opens")
    func nextTouchIsFree() {
        let arbiter = ShellSwipeArbiter()
        _ = arbiter.beginTouch()
        _ = arbiter.owner(start: tile, translation: CGSize(width: -80, height: 0))
        #expect(arbiter.claim.taken)
        _ = arbiter.beginTouch()
        #expect(!arbiter.claim.taken)
        #expect(RTap.fires(arbiter: arbiter))
    }

    @Test("F311 outside the shell a button always fires")
    func noShell() {
        #expect(RTap.fires(arbiter: nil))
    }

    @Test("F311 VoiceOver or Switch Control running: an activation is never refused, even while a drag holds its claim")
    func assistiveAlwaysFires() {
        let arbiter = ShellSwipeArbiter()
        _ = arbiter.beginTouch()
        _ = arbiter.owner(start: tile, translation: CGSize(width: -80, height: 0))
        #expect(!RTap.fires(arbiter: arbiter, assistive: false))
        #expect(RTap.fires(arbiter: arbiter, assistive: true))
        #expect(RTap.fires(arbiter: nil, assistive: true))
    }
}
