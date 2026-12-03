//
//  ShellSwipeRuleTests.swift
//  B.tab-swipe (change 2 · F119 F125 F131, pick A "zones"): who gets a sideways swipe, where a release
//  lands, and how the strip gives past its ends.
//
import CoreGraphics
@testable import Retrospect
import SwiftUI
import Testing
import UIKit

/// Whether the hosted stack is on screen (taken away to check its flag goes with it).
@MainActor
@Observable
private final class StackMount {
    var shown = true
}

/// The real You stack under a shell's arbiter, as `LiveYouRoot` mounts it.
private struct YouStackHost: View {
    let mount: StackMount
    let navigator: YouNavigator

    var body: some View {
        if mount.shown {
            YouStack(data: SampleYou(), navigator: navigator) { Text(verbatim: "you") }
        }
    }
}

struct ShellSwipeRuleTests {
    typealias Touch = ShellSwipeRule.Touch

    @Test("a swipe that starts on a card is the card's, on every tab")
    func card() {
        for tab in RTab.allCases {
            #expect(ShellSwipeRule.owner(Touch(tab: tab, across: -30, down: 2, onCard: true)) == .card)
        }
    }

    @Test("on the journal: right is the drawer, left turns the page; with the drawer open, both are the drawer's")
    func journal() {
        #expect(ShellSwipeRule.owner(Touch(tab: .journal, across: 30, down: 0)) == .drawer)
        #expect(ShellSwipeRule.owner(Touch(tab: .journal, across: -30, down: 0)) == .pages)
        #expect(ShellSwipeRule.owner(Touch(tab: .journal, across: -30, down: 0, drawerOpen: true)) == .drawer)
        #expect(ShellSwipeRule.owner(Touch(tab: .journal, across: 30, down: 0, drawerOpen: true)) == .drawer)
    }

    @Test("everywhere else the app's background turns pages, both ways")
    func otherTabs() {
        for tab in [RTab.podcasts, .goals, .you] {
            #expect(ShellSwipeRule.owner(Touch(tab: tab, across: 30, down: 0)) == .pages)
            #expect(ShellSwipeRule.owner(Touch(tab: tab, across: -30, down: 0)) == .pages)
        }
    }

    @Test("a mostly vertical touch scrolls; the keyboard up or an entry pushed takes no sideways swipe")
    func nobody() {
        #expect(ShellSwipeRule.owner(Touch(tab: .goals, across: 10, down: 30)) == .nobody)
        #expect(ShellSwipeRule.owner(Touch(tab: .goals, across: 30, down: 0, keyboardUp: true)) == .nobody)
        #expect(ShellSwipeRule.owner(Touch(tab: .journal, across: 30, down: 0, entryPushed: true)) == .nobody)
    }

    @Test("a release turns one page when its projected end passes a third of the width, never past the ends")
    func landing() {
        #expect(ShellSwipeRule.landing(from: 1, projected: -200, width: 402, count: 4) == 2)
        #expect(ShellSwipeRule.landing(from: 1, projected: 200, width: 402, count: 4) == 0)
        #expect(ShellSwipeRule.landing(from: 1, projected: -100, width: 402, count: 4) == 1)
        #expect(ShellSwipeRule.landing(from: 3, projected: -900, width: 402, count: 4) == 3)
        #expect(ShellSwipeRule.landing(from: 0, projected: 900, width: 402, count: 4) == 0)
    }

    @Test("the strip follows the finger 1:1 and stiffens past the first and last page")
    func pull() {
        #expect(ShellSwipeRule.pull(-80, index: 1, count: 4, width: 402) == -80)
        let past = ShellSwipeRule.pull(-80, index: 3, count: 4, width: 402)
        #expect(past < 0 && past > -80)
        let before = ShellSwipeRule.pull(80, index: 0, count: 4, width: 402)
        #expect(before > 0 && before < 80)
    }

    @Test("cancelling a page drag clears displacement and restores vertical scrolling")
    func cancellationClearsPaging() {
        var drag = ShellPagerDrag()
        drag.paging = true
        drag.pull = ShellSwipeRule.pull(-120, index: 1, count: 4, width: 402)
        #expect(drag.paging && drag.pull != 0)
        drag.cancel()
        #expect(drag.pull == 0)
        #expect(!drag.paging)
        // A cancellation at rest is harmless; the following drag starts from the page's resting position.
        drag.cancel()
        drag.paging = true
        drag.pull = ShellSwipeRule.pull(50, index: 1, count: 4, width: 402)
        #expect(drag.pull == 50)
        #expect(drag.paging)
    }

    @Test("F554: a page pushed over any tab keeps the sideways swipe for its own back")
    func pushedOverAnyTab() {
        for tab in RTab.allCases {
            for across: CGFloat in [-40, 40] {
                #expect(ShellSwipeRule.owner(.init(tab: tab, across: across, down: 0, entryPushed: true)) == .nobody)
            }
        }
        #expect(ShellSwipeRule.owner(.init(tab: .you, across: 40, down: 0)) == .pages)
    }

    @Test("F554: each tab's stack reports its own push")
    @MainActor
    func arbiterPerTab() {
        let arbiter = ShellSwipeArbiter()
        arbiter.report(.you, pushed: true)
        arbiter.tab = .you
        #expect(arbiter.owner(start: .zero, translation: CGSize(width: 40, height: 0)) == .nobody)
        arbiter.beginTouch()
        arbiter.tab = .podcasts
        #expect(arbiter.owner(start: .zero, translation: CGSize(width: 40, height: 0)) == .pages)
        arbiter.report(.journal, pushed: true)
        #expect(arbiter.pushed == [.you, .journal])
        arbiter.report(.you, pushed: false)
        #expect(arbiter.pushed == [.journal])
    }

    @Test("F554: the you stack itself reports a page pushed over it, its pop, and its own going away")
    @MainActor
    func youStackReports() async throws {
        let arbiter = ShellSwipeArbiter()
        let navigator = YouNavigator()
        let mount = StackMount()
        // in the app's own scene where there is one, as the shell's layout tests host theirs: state changes need a live window
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 874))
        window.rootViewController = UIHostingController(
            rootView: YouStackHost(mount: mount, navigator: navigator).environment(\.shellSwipe, arbiter)
        )
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        // Waits (up to two seconds) for the stack's report to reach the arbiter.
        func reports(_ expected: Set<RTab>) async throws -> Bool {
            for _ in 0 ..< 100 where arbiter.pushed != expected {
                try await Task.sleep(for: .milliseconds(20))
            }
            return arbiter.pushed == expected
        }
        try await Task.sleep(for: .milliseconds(100))
        #expect(arbiter.pushed.isEmpty, "the tab page alone: the swipe is the pager's")
        navigator.push(.whatIKnow)
        let pushed = try await reports([.you])
        #expect(pushed, "the wiring: YouStack reports its push (without it a swipe on the page turns to goals)")
        arbiter.tab = .you
        #expect(arbiter.owner(start: .zero, translation: CGSize(width: 40, height: 0)) == .nobody)
        navigator.pop()
        let popped = try await reports([])
        #expect(popped, "back on the tab page")
        // a stack that starts with a page already pushed (no push racing the pop above), then goes away
        let deep = YouNavigator(path: [.whatIKnow])
        window.rootViewController = UIHostingController(
            rootView: YouStackHost(mount: mount, navigator: deep).environment(\.shellSwipe, arbiter)
        )
        let again = try await reports([.you])
        #expect(again, "a stack mounted with a page pushed reports it at once")
        mount.shown = false
        let gone = try await reports([])
        #expect(gone, "a stack that goes away takes its own flag with it")
    }
}
