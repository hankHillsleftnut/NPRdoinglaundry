//
//  ShellSwipe.swift
//  B.tab-swipe (change 2 · F119 F125 F131, pick A "zones"): who gets a sideways swipe. The four pages sit
//  side by side and follow the finger; the journals (the drawer) are one stop left of the conversation.
//  The rule, decided once per touch by where it starts and which way it first goes:
//    1. the keyboard is up, or the touch goes more down than across: nobody (the page scrolls);
//    2. it starts on a card that has its own swipe (`.shellSwipeZone()`, e.g. a goal card's delete): the card;
//    3. on the journal tab: the drawer is open, or the finger goes right: the drawer (B3-L1's turn);
//       an entry is pushed over the journal: nobody (back is the entry page's own);
//    4. everything else: the pages.
//  The shell's pager and the journal's drawer both watch the same touch; whichever sees it first decides,
//  and the other reads the same answer (`ShellSwipeArbiter`), so two things never move at once.
//
import SwiftUI

enum ShellSwipeOwner: Equatable {
    case nobody, card, drawer, pages
}

/// The rule, pure, so every case is tested without touches.
enum ShellSwipeRule {
    struct Touch: Equatable {
        var tab: RTab
        var across: CGFloat
        var down: CGFloat
        var onCard = false
        var drawerOpen = false
        var entryPushed = false
        var keyboardUp = false
    }

    static func owner(_ touch: Touch) -> ShellSwipeOwner {
        if touch.keyboardUp || abs(touch.down) > abs(touch.across) || touch.across == 0 {
            return .nobody
        }
        if touch.onCard {
            return .card
        }
        if touch.tab == .journal {
            if touch.entryPushed {
                return .nobody
            }
            if touch.drawerOpen || touch.across > 0 {
                return .drawer
            }
        }
        return .pages
    }

    /// The next page a release lands on: one step the way the finger was heading when its projected end
    /// passes motion.gesture.drawerCommit of a page's width (the drawer's own share), held to the four.
    static func landing(from index: Int, projected: CGFloat, width: CGFloat, count: Int) -> Int {
        guard RGesture.commits(projected: abs(projected), travel: width, share: RNumber.motionGestureDrawerCommit) else { return index }
        let next = projected < 0 ? index + 1 : index - 1
        return min(max(next, 0), count - 1)
    }

    /// The pages' offset while the finger is down: 1:1, stiffening past the first and the last page.
    static func pull(_ across: CGFloat, index: Int, count: Int, width: CGFloat) -> CGFloat {
        if index == 0, across > 0 {
            return RGesture.rubberBand(overshoot: across, range: width)
        }
        if index == count - 1, across < 0 {
            return RGesture.rubberBand(overshoot: across, range: width)
        }
        return across
    }
}

/// The one answer per touch, shared by the pager and the drawer. Not observed: gestures read it between frames.
@MainActor
final class ShellSwipeArbiter {
    /// Kept up to date by the shell (the tab up, the keyboard) and by the journal's drawer and stack.
    var tab: RTab = .journal
    var keyboardUp = false
    var drawerOpen = false
    var entryPushed = false
    /// Cards with their own swipe, in global space.
    var cards: [String: CGRect] = [:]
    private var start: CGPoint?
    private var decided: ShellSwipeOwner = .nobody
    /// The last event of the touch decided: a touch's events come every frame, so a longer pause is a new touch
    /// (even one that starts on the very same point).
    private var seen = Date.distantPast
    static let touchGap: TimeInterval = 0.25 // literal-ok: longer than any frame gap within one touch

    /// The owner of the touch that started at `value.startLocation` (global space): decided by the first
    /// gesture to ask, then the same for every other.
    func owner(of value: DragGesture.Value) -> ShellSwipeOwner {
        owner(start: value.startLocation, translation: value.translation, time: value.time)
    }

    /// The same, from the drag's parts (so it is tested without touches).
    func owner(start point: CGPoint, translation: CGSize, time: Date) -> ShellSwipeOwner {
        defer { seen = time }
        if start == point, time.timeIntervalSince(seen) < Self.touchGap {
            return decided
        }
        start = point
        let onCard = cards.values.contains { $0.contains(point) }
        decided = ShellSwipeRule.owner(.init(
            tab: tab, across: translation.width, down: translation.height, onCard: onCard,
            drawerOpen: drawerOpen, entryPushed: entryPushed, keyboardUp: keyboardUp
        ))
        return decided
    }

    /// f240: true while the touch now lifting moved as a drag (the drawer, the pages, a card's swipe or a scroll
    /// that reached the shell). Its lift is not a tap: a button whose tap writes the person's data checks this
    /// first. The drawer and the pages move under the finger 1:1, so a drag that starts on a button keeps the
    /// finger on it and the button would otherwise fire on the lift.
    func claimsTap(at now: Date = .now) -> Bool {
        now.timeIntervalSince(seen) < Self.touchGap
    }
}

extension EnvironmentValues {
    /// The shell's arbiter; nil outside the shell (the drawer then keeps its own edge rule).
    @Entry var shellSwipe: ShellSwipeArbiter?
}

extension View {
    /// Marks a card that swipes on its own (its delete): a sideways swipe that starts on it is the card's,
    /// never the page's (F131).
    func shellSwipeZone(_ id: String) -> some View {
        modifier(ShellSwipeZone(id: id))
    }
}

private struct ShellSwipeZone: ViewModifier {
    let id: String
    @Environment(\.shellSwipe) private var arbiter

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { arbiter?.cards[id] = $0 }
            .onDisappear { arbiter?.cards[id] = nil }
    }
}
