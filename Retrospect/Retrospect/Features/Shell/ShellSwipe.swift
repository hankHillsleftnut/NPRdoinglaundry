//
//  ShellSwipe.swift
//  B.tab-swipe (change 2 · F119 F125 F131, pick A "zones"): who gets a sideways swipe. The four pages sit
//  side by side and follow the finger; the journals (the drawer) are one stop left of the conversation.
//  The rule, decided once per touch by where it starts and which way it first goes:
//    1. the keyboard is up, or the touch goes more down than across: nobody (the page scrolls);
//       C1 (7 Dec, `-DemoKeySwipe A|B`, `ShellKeySwipe`): the keyboard no longer counts, the swipe is judged as
//       without it, and the field lets go as the pages or the drawer take it;
//    2. it starts on a card that has its own swipe (`.shellSwipeZone()`, e.g. a goal card's delete): the card;
//    3. a page is pushed over the tab up (an entry, "what I know", a goal): nobody, back is the page's own (F554);
//       on the journal tab: the drawer is open, or the finger goes right: the drawer (B3-L1's turn);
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

    /// `keySwipe`: C1's way with the keyboard up. Today's (the default) gives the swipe to nobody; A and B judge it
    /// as if the keyboard were down.
    static func owner(_ touch: Touch, keySwipe: ShellKeySwipe = .today) -> ShellSwipeOwner {
        if (touch.keyboardUp && !keySwipe.movesCanvas) || abs(touch.down) > abs(touch.across) || touch.across == 0 {
            return .nobody
        }
        if touch.onCard {
            return .card
        }
        // F554: a page pushed over any tab keeps the sideways swipe for its own back, never the tabs
        if touch.entryPushed {
            return .nobody
        }
        if touch.tab == .journal {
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

    /// F568: where a released strip goes and how fast it starts. The tab up does not change at the lift: the strip
    /// springs on to `rest` (one page-width toward the landing page, or back to 0) and the tab changes once it is
    /// there, so the work a new tab sets off (every page told who is shown, their loads) never lands on the
    /// frames of the spring. `speed` is the finger's, toward the rest, as a share of the way still to go per second.
    struct Release: Equatable {
        var rest: CGFloat
        var speed: Double
    }

    static func release(pull: CGFloat, from index: Int, to target: Int, width: CGFloat, velocity: CGFloat) -> Release {
        let rest = -CGFloat(target - index) * width
        // what is left of the way, as the strip would read with the landing page already up
        let left = pull - rest
        let toward = (left > 0 ? -1 : 1) * velocity
        let cap = releaseCap(distance: left)
        // an outward flick (away from the rest: the last page pulled into its rubber band and let go still moving out)
        // keeps the drawer's cap. The forward cap is about passing the landing; outward, it would throw the strip on
        let speed = RGesture.release(velocity: toward, distance: -left)
        return Release(rest: rest, speed: max(-DrawerTurn.releaseCap, min(speed, cap)))
    }

    /// F571 (TARGETS 5, 6): how fast a release may start the pager's spring, as a share of the way left per second.
    /// The drawer's cap (10) is for a page with a stop 28 pt past its end; held to it, a hard flick near its landing
    /// lost two thirds of its speed in one frame (2,880 to 940 pt/s). The pager has no stop, only pages either
    /// side, so its cap is the speed at which the sheet spring passes the landing by `releaseOvershoot` points:
    /// the shorter the way left, the higher the share. `releaseOvershoots` is the sheet spring's own answer
    /// (response 0.40, damping 0.86, closed form), start speed against the share of the way it then runs past; the
    /// tests solve the spring again and hold every release to the limit. The cap is never under the drawer's 10, as
    /// before: on a page wider than about 750 pt (an iPad) the spring at 10 already passes by more than 6 pt (0.8%
    /// of the way), which is what it did before this cap existed. The 6 pt holds on a phone's width.
    static func releaseCap(distance: CGFloat) -> Double {
        let allowed = abs(distance) >= 1 ? Double(releaseOvershoot / abs(distance)) : 1
        let table = releaseOvershoots
        guard allowed > table[0].past else { return table[0].speed }
        for (low, high) in zip(table, table.dropFirst()) where allowed <= high.past {
            return low.speed + (high.speed - low.speed) * (allowed - low.past) / (high.past - low.past)
        }
        return table[table.count - 1].speed
    }

    /// The furthest a released page may run past its landing before it comes back (TARGETS 6: under 8).
    static let releaseOvershoot: CGFloat = 6 // literal-ok: points past the landing, under the target's 8
    /// The sheet spring's overshoot (a share of the way) at each start speed (shares of the way per second).
    static let releaseOvershoots: [(speed: Double, past: Double)] = [ // literal-ok: the sheet spring solved, see the tests
        (10, 0.00798), (15, 0.02033), (20, 0.05941), (25, 0.12959), (30, 0.22084),
    ]

    /// F571 (TARGETS 4, 13): the finger's travel since the swipe was recognised. A drag is only recognised some
    /// points in (the 8 pt threshold, and more on a fast finger: 19 to 36 pt), and following the raw travel made the
    /// page jump that far on its first frame. A page at rest now starts from its rest and follows 1:1 from there, and
    /// where a release lands is judged on the same caught travel, so the decision matches what is on screen. A swipe
    /// that catches a landing still in flight is as it was: the landing is finished first, then the strip follows.
    static func caught(_ across: CGFloat, slop: CGFloat) -> CGFloat {
        across - slop
    }

    /// F568: how long after the lift the strip counts as at rest: the sheet spring's response, by when it is within
    /// a point or two of its landing (TARGETS 10: within 4 pt at 200 to 250 ms). The spring's own tail runs on after it.
    static let landingTime: Double = RNumber.motionSpringSheetResponse

    /// F568: a landing the strip is springing to; the tab changes when it gets there (or the moment anything else
    /// needs the tab to be right: a new swipe, a tap on the bar).
    struct Landing: Equatable {
        var from: RTab
        var to: RTab
        var id: Int
    }

    /// F308: what the journal lifts the mini-player by: its box, or nothing under a pushed entry (the entry page ends
    /// at the bar, with the player just above it).
    static func journalLift(box: CGFloat, entryPushed: Bool) -> CGFloat {
        entryPushed ? 0 : box
    }

    /// Where the strip of pages is: the tab up, and the pull on it (the finger's, or what is left of a landing).
    struct Turn: Equatable {
        var selection: RTab
        var strip: [RTab]
        var pull: CGFloat
        var width: CGFloat

        /// F300: the tab whose page is mostly on screen: the one up, or its neighbour once the pull passes half a page.
        var shown: RTab {
            guard width > 0, let here = strip.firstIndex(of: selection) else { return selection }
            let steps = Int((-pull / width).rounded())
            return strip[min(max(here + steps, 0), strip.count - 1)]
        }

        /// F308: how far the mini-player is lifted above the bar's own gap. At rest, the lift of the tab it rests on
        /// (the journal's box on the journal, nothing elsewhere); while the strip is pulled, the share of the way from
        /// the page up to the one coming in, so the player goes from one rest to the other with the finger.
        func lift(rest: RTab, of tab: (RTab) -> CGFloat) -> CGFloat {
            guard pull != 0, width > 0, let here = strip.firstIndex(of: selection) else { return tab(rest) }
            let next = here + (pull < 0 ? 1 : -1)
            let from = tab(selection)
            let toward = strip.indices.contains(next) ? tab(strip[next]) : from
            return from + (toward - from) * min(abs(pull) / width, 1)
        }
    }

    /// F315: what a tap on a tab does to the strip. The pages turn the way a swipe to that tab would turn them,
    /// in one move across any page between; Reduce Motion (or nothing to turn) only switches.
    struct TapTurn: Equatable {
        /// The page the strip lands on.
        var target: RTab
        /// How many pages the strip turns, signed as a swipe is: positive when the pages move left (a tab further
        /// along the bar), negative when they move right.
        var steps: Int
        /// The pages that pass through the screen on the way, in order, the target last: built before the turn.
        var crossed: [RTab]

        /// Whether the pages slide (a turn of at least one page, with motion allowed).
        var slides: Bool {
            steps != 0
        }
    }

    /// The turn for a tap on `tab` with `selection` up. Nil when `tab` has no page in the strip.
    static func tapTurn(to tab: RTab, from selection: RTab, strip: [RTab], reduceMotion: Bool) -> TapTurn? {
        guard let target = strip.firstIndex(of: tab) else { return nil }
        guard !reduceMotion, let here = strip.firstIndex(of: selection), here != target else {
            return TapTurn(target: tab, steps: 0, crossed: [])
        }
        let way = target > here ? 1 : -1
        let crossed = stride(from: here + way, through: target, by: way).map { strip[$0] }
        return TapTurn(target: tab, steps: target - here, crossed: crossed)
    }
}

/// The one answer per touch, shared by the pager and the drawer. Not observed: gestures read it between frames.
@MainActor
final class ShellSwipeArbiter {
    /// Kept up to date by the shell (the tab up, the keyboard) and by the journal's drawer and stack.
    var tab: RTab = .journal
    var keyboardUp = false {
        didSet {
            // C1: a keyboard that comes up again starts clean; its next lowering is its own
            if keyboardUp {
                keyLowered = false
            }
        }
    }

    var drawerOpen = false
    /// C1: what a sideways swipe does with the keyboard up (today's unless launched with `-DemoKeySwipe A|B`).
    var keySwipe = ShellKeySwipe.current
    /// C1 A, B: lets the focused field go. The shell's own; a test puts a counter here.
    var lowerKeyboard: @MainActor () -> Void = ShellKeySwipe.lowerKeyboard
    /// C1 A, B: a swipe lowered the keyboard, so the tab bar rides back with it (`ShellBarKeyRise`). Cleared when
    /// the keyboard next comes up.
    private(set) var keyLowered = false
    /// C1 B: this touch began with the keyboard up, so its first 64 pt is the keyboard's turn (`followed`).
    private(set) var keyGated = false
    /// F554: the tabs with a page pushed over them (each tab's stack reports its own, `shellReportsPushed`).
    private(set) var pushed: Set<RTab> = []

    func report(_ tab: RTab, pushed isPushed: Bool) {
        if isPushed {
            pushed.insert(tab)
        } else {
            pushed.remove(tab)
        }
    }

    /// Cards with their own swipe, in global space.
    var cards: [String: CGRect] = [:]
    private var decided: ShellSwipeOwner? {
        didSet {
            let taken = decided != nil
            if claim.taken != taken {
                claim.taken = taken
            }
        }
    }

    /// F311: observed by a pressed button only, so its pressed look relaxes the moment a drag takes the touch.
    let claim = ShellTapClaim()
    /// When the last contact lifted (system uptime); a claim outlives its lift by `claimHold` and no longer.
    private var liftedAt: TimeInterval?
    /// How long after the lift a drag still owns the tap: enough for the lift's own tap to be refused, short enough
    /// that a button the shell never sees touched (a sheet's, VoiceOver's) is not held by an old drag.
    static let claimHold: TimeInterval = 0.5 // literal-ok: half a second after the lift
    private(set) var touchID = 0
    private(set) var isTouching = false

    /// The shell observes contact even before the drag threshold, so a fresh tap never inherits a drag's lift.
    @discardableResult
    func beginTouch() -> Int {
        touchID += 1
        isTouching = true
        liftedAt = nil
        decided = nil
        keyGated = false
        return touchID
    }

    /// End or cancellation. Keep the drag's decision through its lift; only a new contact clears it.
    func endTouch(_ id: Int, at now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        guard id == touchID else { return }
        isTouching = false
        liftedAt = now
        // the pressed look is free again; the tap itself stays refused for `claimHold`
        if claim.taken {
            claim.taken = false
        }
    }

    func owner(of value: DragGesture.Value) -> ShellSwipeOwner {
        owner(start: value.startLocation, translation: value.translation)
    }

    /// Both drag recognizers read the same decision until the contact ends, regardless of pauses or reversal.
    func owner(start point: CGPoint, translation: CGSize) -> ShellSwipeOwner {
        if let decided {
            return decided
        }
        let onCard = cards.values.contains { $0.contains(point) }
        let owner = ShellSwipeRule.owner(.init(
            tab: tab, across: translation.width, down: translation.height, onCard: onCard,
            drawerOpen: drawerOpen, entryPushed: pushed.contains(tab), keyboardUp: keyboardUp
        ), keySwipe: keySwipe)
        decided = owner
        // C1 A, B: in the frame the canvas takes the swipe, the field lets go and the keyboard starts down on its
        // own curve. Asked with no keyboard showing too (a hardware keyboard): leaving a page drops focus, and
        // the draft stays. Never asked in today's way
        if keySwipe.letsGo(owner) {
            keyGated = keySwipe.gates(owner, keyboardUp: keyboardUp)
            if keyboardUp {
                keyLowered = true
            }
            lowerKeyboard()
        }
        return owner
    }

    /// C1 B: what the pages (or the drawer) follow for a caught finger travel: all of it, except on a touch that
    /// began with the keyboard up, where the first 64 pt only leans the page (`ShellKeySwipe.gated`).
    func followed(_ caught: CGFloat) -> CGFloat {
        keyGated ? ShellKeySwipe.gated(caught) : caught
    }

    /// C1 B: the page's speed for the finger's, at that caught travel (1 except inside the keyboard's turn).
    func followedSpeed(_ velocity: CGFloat, caught: CGFloat) -> CGFloat {
        keyGated ? velocity * ShellKeySwipe.gatedSlope(caught) : velocity
    }

    /// f240: any drag that reached the shell claims this touch's lift, including a vertical scroll.
    /// F311: every button under the shell asks this (`RTap`), so a touch that became a swipe or a scroll never
    /// fires a tap on release. The claim ends with the next contact, or `claimHold` after the lift.
    func claimsTap(at now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Bool {
        guard decided != nil else { return false }
        guard !isTouching, let liftedAt else { return true }
        return now - liftedAt < Self.claimHold
    }
}

/// Whether a drag has taken the touch that is down now. Its own object so only what reads it redraws.
@MainActor
@Observable
final class ShellTapClaim {
    var taken = false
}

/// The pager's transient displacement and scroll lock, cleared together if the system cancels the drag.
struct ShellPagerDrag {
    var pull: CGFloat = 0
    var paging = false

    mutating func cancel() {
        self = Self()
    }
}

extension EnvironmentValues {
    /// The shell's arbiter; nil outside the shell (the drawer then keeps its own edge rule).
    @Entry var shellSwipe: ShellSwipeArbiter?
}

/// F554: a tab's stack tells the shell when a page is pushed over it, so a sideways swipe goes back, not to the next tab.
private struct ShellReportsPushed: ViewModifier {
    let tab: RTab
    let pushed: Bool
    @Environment(\.shellSwipe) private var arbiter

    func body(content: Content) -> some View {
        content
            .onChange(of: pushed, initial: true) { _, isPushed in arbiter?.report(tab, pushed: isPushed) }
            // a stack that goes away takes back only what it reported: when one stack replaces another on the same
            // tab, the new one can appear (and report its page) before the old one disappears
            .onDisappear {
                if pushed {
                    arbiter?.report(tab, pushed: false)
                }
            }
    }
}

extension View {
    func shellReportsPushed(_ tab: RTab, _ pushed: Bool) -> some View {
        modifier(ShellReportsPushed(tab: tab, pushed: pushed))
            // O2 B: the pill at the foot steps out over a pushed page
            .shellFootReportsPushed(pushed)
    }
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

/// Every contact on the shell, seen before a drag is recognised, including a new tap straight after a drag (F311).
/// F568: the contact's id lives here and not in the shell's own state: it changes on every touch down and lift, and
/// in the shell it ran the shell's whole body twice a touch (any tap, any scroll) and once at every swipe's lift.
struct ShellTouches: ViewModifier {
    let arbiter: ShellSwipeArbiter
    /// The contact ended and the arbiter knows: the shell lets go of a drag the system took away.
    let lifted: () -> Void
    @GestureState private var touchID: Int?

    func body(content: Content) -> some View {
        content
            .simultaneousGesture(
                DragGesture(minimumDistance: RDimension.space0, coordinateSpace: .global)
                    .updating($touchID) { _, id, _ in
                        if id == nil {
                            id = arbiter.beginTouch()
                        }
                    }
            )
            .onChange(of: touchID) { ended, current in
                guard current == nil, let ended else { return }
                // Let onEnded land normally first.
                Task { @MainActor in
                    guard touchID == nil, arbiter.touchID == ended else { return }
                    arbiter.endTouch(ended)
                    lifted()
                }
            }
    }
}
