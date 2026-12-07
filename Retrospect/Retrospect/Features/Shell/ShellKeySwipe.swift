//
//  ShellKeySwipe.swift
//  C1 (7 Dec): a sideways swipe with the keyboard up, three ways, picked at launch with `-DemoKeySwipe today|A|B`
//  (the same shape as the demo's look switches in V4Look.swift; it lives here because the shell is not debug only).
//    today: the keyboard is up, so the swipe belongs to nobody. Nothing moves.
//    A: the swipe is the canvas's from its first frame. The page follows 1:1, the field lets go in that frame and
//       the keyboard steps down on the system's own curve. The draft stays in its field.
//    B: the same, but the first 64 pt of the swipe is the keyboard's turn: the page only leans (up to 8 pt), then
//       follows 1:1 from where it leaned.
//  In A and B the tab bar comes back riding the keyboard down (`ShellBarKeyRise`). Today is the default until one
//  is picked. C3 is untouched: an open session is a cover over the shell, so a sideways swipe inside it closes the
//  session and never reaches this rule.
//
import SwiftUI
import UIKit

enum ShellKeySwipe: String, CaseIterable {
    /// Today: with the keyboard up a sideways swipe has no owner.
    case today
    /// C1 A: the canvas moves, the keyboard steps down.
    case a = "A"
    /// C1 B: the keyboard first (64 pt), then the page.
    case b = "B"

    static let flag = "-DemoKeySwipe"

    /// Read once at launch. A release build is always today's.
    static let current: ShellKeySwipe = {
        #if DEBUG
        return from(ProcessInfo.processInfo.arguments)
        #else
        return .today
        #endif
    }()

    /// The option named after the flag ("a" and "b" count too); anything else is today's.
    static func from(_ args: [String]) -> ShellKeySwipe {
        guard let index = args.firstIndex(of: flag), index + 1 < args.count else { return .today }
        let name = args[index + 1]
        return allCases.first { $0.rawValue.lowercased() == name.lowercased() } ?? .today
    }

    /// C1 A, B: the keyboard no longer takes a sideways swipe away from the canvas.
    var movesCanvas: Bool {
        self != .today
    }

    /// C1 A, B: the focused field lets go when the pages or the drawer own the swipe (a card's own swipe and a
    /// pushed page's back keep the keyboard, as they keep the touch).
    func letsGo(_ owner: ShellSwipeOwner) -> Bool {
        movesCanvas && (owner == .pages || owner == .drawer)
    }

    /// C1 B: this touch's travel is held behind the keyboard's turn (only when the keyboard was up as it was owned).
    func gates(_ owner: ShellSwipeOwner, keyboardUp: Bool) -> Bool {
        self == .b && keyboardUp && letsGo(owner)
    }

    // MARK: - B: the keyboard's turn (C1 NOTES standard 13, designed)

    /// The keyboard's turn: the first 64 pt of caught travel.
    static let turn: CGFloat = RDimension.space16
    /// How far the page leans during the keyboard's turn: 8 pt at most.
    static let lean: CGFloat = RDimension.space2
    /// The lean eases out over this length: 8 * (1 - e^(-c / 24)).
    static let leanEase: CGFloat = RDimension.space6

    /// C1 B: the page's travel for a caught finger travel. It leans through the keyboard's turn, then follows 1:1
    /// from where it leaned, so there is no jump at the 64 pt line.
    static func gated(_ caught: CGFloat) -> CGFloat {
        let travel = abs(caught)
        let leaned = lean * (1 - exp(-min(travel, turn) / leanEase))
        let followed = leaned + max(travel - turn, 0)
        return caught < 0 ? -followed : followed
    }

    /// C1 B: the page's speed as a share of the finger's at that travel, so a release inside the keyboard's turn
    /// starts its spring from the page's own speed and not the finger's.
    static func gatedSlope(_ caught: CGFloat) -> CGFloat {
        let travel = abs(caught)
        return travel < turn ? lean / leanEase * exp(-travel / leanEase) : 1
    }

    // MARK: - The tab bar riding the keyboard back (C1 NOTES standard 5, designed)

    /// The bar rises this far as the keyboard goes down: 12 pt, the mini player's lift.
    static let barRise: CGFloat = RDimension.space3
    /// The bar's fade runs ahead of the keyboard: opacity 1 - 1.25k, so it stays clear until the keys are a fifth down.
    static let barFadeLead: CGFloat = 1.25 // literal-ok: C1 standard 5, designed

    /// The bar's opacity with the keyboard at `k` (1 up, 0 down).
    static func barOpacity(_ k: CGFloat) -> CGFloat {
        min(max(1 - barFadeLead * k, 0), 1)
    }

    /// How far under its rest the bar sits with the keyboard at `k`. Never above its rest (the spring's tail is held).
    static func barDrop(_ k: CGFloat) -> CGFloat {
        barRise * min(max(k, 0), 1)
    }

    /// Lets the focused field go, so the keyboard starts down. The draft is the field's own and stays.
    @MainActor
    static func lowerKeyboard() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }
}

/// C1 A, B: the tab bar comes back riding the keyboard down, after a swipe lowered it: it rises 12 pt and fades in
/// on the keyboard's own curve, so it is there when the page lands. After any other way of lowering the keyboard
/// (Return, a scroll) and in today's way it is simply there, as before. Reduce Motion: the fade only.
struct ShellBarKeyRise: ViewModifier {
    /// The keyboard's progress the bar reads: 1 as it comes back after a key swipe, 0 at rest.
    @State private var k: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// `rides`: this bar is coming back because a swipe lowered the keyboard.
    init(rides: Bool) {
        _k = State(initialValue: rides ? 1 : 0)
    }

    func body(content: Content) -> some View {
        content
            .modifier(ShellBarKeyRide(k: k, rises: !reduceMotion))
            .onAppear {
                guard k != 0 else { return }
                withAnimation(RMotion.gated(RMotion.keyboardFall, reduceMotion: reduceMotion)) { k = 0 }
            }
    }
}

/// The bar drawn at the keyboard's progress; animatable, so the fade's lead holds on every frame.
private struct ShellBarKeyRide: ViewModifier, Animatable {
    var k: CGFloat
    let rises: Bool

    var animatableData: CGFloat {
        get { k }
        set { k = newValue }
    }

    func body(content: Content) -> some View {
        content
            .opacity(ShellKeySwipe.barOpacity(k))
            .offset(y: rises ? ShellKeySwipe.barDrop(k) : RDimension.space0)
    }
}
