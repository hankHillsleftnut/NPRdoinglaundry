//
//  ShellKeySwipeTests.swift
//  C1 (7 Dec): a sideways swipe with the keyboard up, behind `-DemoKeySwipe today|A|B`. Today's way is the default;
//  A gives the swipe to the canvas and lets the field go; B holds the page behind the keyboard's 64 pt turn.
//
import CoreGraphics
import Foundation
@testable import Retrospect
import Testing

/// Counts the asks to let the field go, in place of the real one.
@MainActor
private final class KeyAsks {
    var asked = 0
}

struct ShellKeySwipeTests {
    typealias Touch = ShellSwipeRule.Touch

    @Test("the flag: today is the default, and A and B exist")
    func flag() {
        #expect(ShellKeySwipe.flag == "-DemoKeySwipe")
        #expect(ShellKeySwipe.allCases == [.today, .a, .b])
        #expect(ShellKeySwipe.current == .today)
        #expect(ShellKeySwipe.from([]) == .today)
        #expect(ShellKeySwipe.from(["-DemoKeySwipe"]) == .today)
        #expect(ShellKeySwipe.from(["-DemoKeySwipe", "today"]) == .today)
        #expect(ShellKeySwipe.from(["-DemoKeySwipe", "A"]) == .a)
        #expect(ShellKeySwipe.from(["-DemoKeySwipe", "B"]) == .b)
        #expect(ShellKeySwipe.from(["-DemoKeySwipe", "b"]) == .b)
        #expect(ShellKeySwipe.from(["-DemoKeySwipe", "C"]) == .today)
        #expect(!ShellKeySwipe.today.movesCanvas)
        #expect(ShellKeySwipe.a.movesCanvas)
        #expect(ShellKeySwipe.b.movesCanvas)
    }

    @Test("today: with the keyboard up a sideways swipe is nobody's, as before")
    func todayRule() {
        for tab in RTab.allCases {
            for across: CGFloat in [-30, 30] {
                #expect(ShellSwipeRule.owner(Touch(tab: tab, across: across, down: 0, keyboardUp: true)) == .nobody)
                #expect(ShellSwipeRule.owner(Touch(tab: tab, across: across, down: 0, keyboardUp: true), keySwipe: .today) == .nobody)
            }
        }
    }

    @Test("A and B: with the keyboard up the swipe is judged as without it")
    func canvasRule() {
        for way in [ShellKeySwipe.a, .b] {
            for tab in RTab.allCases {
                for across: CGFloat in [-30, 30] {
                    let up = Touch(tab: tab, across: across, down: 0, keyboardUp: true)
                    let down = Touch(tab: tab, across: across, down: 0)
                    #expect(ShellSwipeRule.owner(up, keySwipe: way) == ShellSwipeRule.owner(down))
                }
            }
            #expect(ShellSwipeRule.owner(Touch(tab: .you, across: 30, down: 0, keyboardUp: true), keySwipe: way) == .pages)
            #expect(ShellSwipeRule.owner(Touch(tab: .journal, across: -30, down: 0, keyboardUp: true), keySwipe: way) == .pages)
            #expect(ShellSwipeRule.owner(Touch(tab: .journal, across: 30, down: 0, keyboardUp: true), keySwipe: way) == .drawer)
            // up and down still scrolls (and lowers the keyboard with the finger, K1); a pushed page keeps its back
            #expect(ShellSwipeRule.owner(Touch(tab: .you, across: 10, down: 30, keyboardUp: true), keySwipe: way) == .nobody)
            #expect(ShellSwipeRule.owner(Touch(tab: .you, across: 30, down: 0, entryPushed: true, keyboardUp: true), keySwipe: way) == .nobody)
            #expect(ShellSwipeRule.owner(Touch(tab: .goals, across: 30, down: 0, onCard: true, keyboardUp: true), keySwipe: way) == .card)
        }
    }

    @Test("who makes the field let go: the pages and the drawer, never a card, a pushed page, or today's way")
    func letsGo() {
        for owner in [ShellSwipeOwner.pages, .drawer] {
            #expect(!ShellKeySwipe.today.letsGo(owner))
            #expect(ShellKeySwipe.a.letsGo(owner))
            #expect(ShellKeySwipe.b.letsGo(owner))
        }
        for way in ShellKeySwipe.allCases {
            #expect(!way.letsGo(.nobody))
            #expect(!way.letsGo(.card))
        }
        #expect(ShellKeySwipe.b.gates(.pages, keyboardUp: true))
        #expect(!ShellKeySwipe.b.gates(.pages, keyboardUp: false))
        #expect(!ShellKeySwipe.a.gates(.pages, keyboardUp: true))
        #expect(!ShellKeySwipe.b.gates(.nobody, keyboardUp: true))
    }

    @Test("A: the field lets go once, in the call that gives the pages the swipe, and the bar is told to ride back")
    @MainActor
    func arbiterLowersOnce() {
        let arbiter = ShellSwipeArbiter()
        let asks = KeyAsks()
        arbiter.lowerKeyboard = { asks.asked += 1 }
        arbiter.keySwipe = .a
        arbiter.tab = .you
        arbiter.keyboardUp = true
        arbiter.beginTouch()
        #expect(arbiter.owner(start: .zero, translation: CGSize(width: 30, height: 0)) == .pages)
        #expect(asks.asked == 1)
        #expect(arbiter.keyLowered)
        #expect(!arbiter.keyGated)
        // the same touch, read again by the pager and the drawer: one answer, one ask
        #expect(arbiter.owner(start: .zero, translation: CGSize(width: 80, height: 0)) == .pages)
        #expect(asks.asked == 1)
        #expect(arbiter.followed(-40) == -40)
        // the keyboard goes down, the flag is still there for the bar; a keyboard that comes up again clears it
        arbiter.keyboardUp = false
        #expect(arbiter.keyLowered)
        arbiter.keyboardUp = true
        #expect(!arbiter.keyLowered)
    }

    @Test("today, an up and down scroll, and a pushed page never ask the field to let go")
    @MainActor
    func arbiterKeepsTheKeyboard() {
        let asks = KeyAsks()
        let today = ShellSwipeArbiter()
        today.lowerKeyboard = { asks.asked += 1 }
        today.tab = .you
        today.keyboardUp = true
        today.beginTouch()
        #expect(today.keySwipe == .today)
        #expect(today.owner(start: .zero, translation: CGSize(width: 30, height: 0)) == .nobody)
        // with no keyboard, today's swipe turns the pages and asks nothing of any field
        today.keyboardUp = false
        today.beginTouch()
        #expect(today.owner(start: .zero, translation: CGSize(width: 30, height: 0)) == .pages)

        let scroll = ShellSwipeArbiter()
        scroll.lowerKeyboard = { asks.asked += 1 }
        scroll.keySwipe = .a
        scroll.tab = .you
        scroll.keyboardUp = true
        scroll.beginTouch()
        #expect(scroll.owner(start: .zero, translation: CGSize(width: 4, height: 30)) == .nobody)

        let pushed = ShellSwipeArbiter()
        pushed.lowerKeyboard = { asks.asked += 1 }
        pushed.keySwipe = .a
        pushed.tab = .you
        pushed.report(.you, pushed: true)
        pushed.keyboardUp = true
        pushed.beginTouch()
        #expect(pushed.owner(start: .zero, translation: CGSize(width: 30, height: 0)) == .nobody)

        #expect(asks.asked == 0)
        #expect(!today.keyLowered)
        #expect(!scroll.keyLowered)
        #expect(!pushed.keyLowered)
    }

    @Test("B: a touch that began with the keyboard up is held behind the keyboard's turn; the next touch is not")
    @MainActor
    func arbiterGates() {
        let arbiter = ShellSwipeArbiter()
        let asks = KeyAsks()
        arbiter.lowerKeyboard = { asks.asked += 1 }
        arbiter.keySwipe = .b
        arbiter.tab = .journal
        arbiter.keyboardUp = true
        arbiter.beginTouch()
        #expect(arbiter.owner(start: .zero, translation: CGSize(width: -30, height: 0)) == .pages)
        #expect(asks.asked == 1)
        #expect(arbiter.keyGated)
        #expect(arbiter.followed(-30) == ShellKeySwipe.gated(-30))
        #expect(abs(arbiter.followed(-30)) < ShellKeySwipe.lean)
        #expect(arbiter.followedSpeed(900, caught: 200) == 900)
        #expect(arbiter.followedSpeed(900, caught: 10) < 900 / 3)
        // the keyboard is down by the next touch: it follows 1:1 from its first frame
        arbiter.keyboardUp = false
        arbiter.beginTouch()
        #expect(arbiter.owner(start: .zero, translation: CGSize(width: -30, height: 0)) == .pages)
        #expect(!arbiter.keyGated)
        #expect(arbiter.followed(-30) == -30)
        #expect(arbiter.followedSpeed(900, caught: 10) == 900)
    }

    @Test("B's numbers: a 64 pt turn, an 8 pt lean, then 1:1 with no jump")
    func gate() {
        #expect(ShellKeySwipe.turn == 64)
        #expect(ShellKeySwipe.lean == 8)
        #expect(ShellKeySwipe.leanEase == 24)
        #expect(ShellKeySwipe.gated(0) == 0)
        // 8 * (1 - e^(-64 / 24)) = 7.44
        #expect(abs(ShellKeySwipe.gated(64) - 7.444) < 0.01)
        #expect(ShellKeySwipe.gated(30) < ShellKeySwipe.lean)
        #expect(ShellKeySwipe.gated(-30) == -ShellKeySwipe.gated(30))
        // past the turn it follows the finger point for point from where it leaned
        #expect(abs(ShellKeySwipe.gated(164) - ShellKeySwipe.gated(64) - 100) < 0.0001)
        #expect(abs(ShellKeySwipe.gated(64.5) - ShellKeySwipe.gated(63.5)) < 1)
        var last: CGFloat = 0
        for travel in stride(from: CGFloat(1), through: 200, by: 1) {
            let now = ShellKeySwipe.gated(travel)
            #expect(now > last)
            #expect(now - last <= 1.0001)
            last = now
        }
        #expect(ShellKeySwipe.gatedSlope(0) == ShellKeySwipe.lean / ShellKeySwipe.leanEase)
        #expect(ShellKeySwipe.gatedSlope(64) == 1)
        #expect(ShellKeySwipe.gatedSlope(-200) == 1)
    }

    @Test("the bar rides the keyboard back: 12 pt, clear until the keys are a fifth down, never past its rest")
    func bar() {
        #expect(ShellKeySwipe.barRise == 12)
        #expect(ShellKeySwipe.barFadeLead == 1.25)
        #expect(ShellKeySwipe.barOpacity(1) == 0)
        #expect(ShellKeySwipe.barOpacity(0.8) == 0)
        #expect(abs(ShellKeySwipe.barOpacity(0.4) - 0.5) < 0.0001)
        #expect(ShellKeySwipe.barOpacity(0) == 1)
        #expect(ShellKeySwipe.barOpacity(-0.02) == 1)
        #expect(ShellKeySwipe.barDrop(1) == 12)
        #expect(ShellKeySwipe.barDrop(0.5) == 6)
        #expect(ShellKeySwipe.barDrop(0) == 0)
        #expect(ShellKeySwipe.barDrop(-0.02) == 0)
    }

    #if DEBUG
    /// C3 stays: an open session is a cover over the shell with its own drag, so a sideways swipe inside it closes
    /// the session and never reaches the pages; with the keyboard up in there, the close still stands aside (T1).
    @Test("C3 is untouched: the open session keeps its own sideways drag")
    func sessionKeepsItsSwipe() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Retrospect")
        let home = try String(contentsOf: root.appendingPathComponent("Sandbox/VoiceDemo/V4Home.swift"), encoding: .utf8)
        let host = try String(contentsOf: root.appendingPathComponent("Sandbox/VoiceDemo/V4Throw.swift"), encoding: .utf8)
        let shell = try String(contentsOf: root.appendingPathComponent("Features/Shell/ShellSwipe.swift"), encoding: .utf8)
        #expect(home.contains(".fullScreenCover(item: $opening"))
        #expect(host.contains("owns = !keyboardUp && (catching ||"))
        #expect(!host.contains("shellSwipe"))
        // the field lets go only where the canvas takes the swipe
        #expect(shell.contains("if keySwipe.letsGo(owner) {"))
    }
    #endif
}
