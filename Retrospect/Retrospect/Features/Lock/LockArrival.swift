//
//  LockArrival.swift
//  F570 (the Face ID lock, B1 · glide): the journal's side of the hand-off. While the app is locked every part of
//  the page under the lock sits at its start (invisible), so nothing of the journal is ever drawn behind the lock
//  and the lock's canvas can be dropped at yes with no flash. As the map's inner ring passes the camera (about
//  0.41 s after yes) the parts are released: the journal's lines settle in from depth along the camera's axis,
//  newest first and 55 ms apart, then the box, the tabs and the title develop in place. These are ordinary SwiftUI
//  springs, started once; no clock of ours runs for them.
//
//  A page that stages its own arrival says so with `LockArrivalStagedKey`: the journal with its thread, and (F614)
//  podcasts with its cards, goals with its cards and You with its map, each on the journal's own springs and
//  stagger (`LockArrivalRole.piece`). Any other page under the lock (a sheet, a pushed page, the first run)
//  dissolves in whole.
//  Reduce Motion: no scale, no blur, no stagger. Everything dissolves in over 160 ms, 60 ms after yes.
//  The quick path (F614, `LockArrivalPace`): when the person needs the app at once the same dissolve plays for
//  everyone, and a touch during any arrival finishes it (`hurried`: nine tenths there in about 70 ms).
//
import SwiftUI

/// What the page under the lock is told.
struct LockArrival: Equatable {
    /// Locked: every part is at its start, invisible.
    var hidden = false
    /// From its release until the words start: the time the map's inner ring takes to pass the camera.
    var delay = 0.0
    /// The page up arrives part by part; otherwise it dissolves in whole.
    var staged = false
    /// The map's centre in the window: the point the lines scale about.
    var centre = CGPoint.zero
    /// The whoosh, or the quick path's dissolve (F614). Decided at yes.
    var pace = LockArrivalPace.full
    /// A touch landed during the arrival: what is left of it finishes now.
    var hurried = false
}

extension EnvironmentValues {
    /// Set by the lock over the root. Without a lock everything is simply there.
    @Entry var lockArrival = LockArrival()
}

/// The order of the hand-off between the lock page and the page under it, in one place so it can be tested.
/// The page under the lock is put at its start when the lock goes up, long before yes; the lock page's canvas can
/// only be dropped while that is so; and the page under it is only released after that. So the journal is never
/// seen behind the lock, and never flashes when the canvas goes.
struct LockHandoff: Equatable {
    /// The lock page draws its canvas (it is opaque). Dropped at yes, over a page that is at its start.
    private(set) var canvas = true
    /// What the page under the lock is told.
    private(set) var arrival = LockArrival()
    /// From yes until the last part has landed (`landed()`): the time a touch can still hurry.
    private(set) var arriving = false

    /// The lock goes up: the page under it goes to its start, at once.
    mutating func lock(staged: Bool, centre: CGPoint) {
        canvas = true
        arriving = false
        arrival = LockArrival(hidden: true, delay: 0, staged: staged, centre: centre)
    }

    /// The page under the lock changed while locked (its thread loaded, another tab): how it will arrive follows.
    /// Not once it has been released: an arrival under way keeps its shape.
    mutating func stage(_ staged: Bool) {
        guard arrival.hidden else { return }
        arrival.staged = staged
    }

    /// Yes: the lock page drops its canvas, and only over a page that is at its start. `centre` is the map's
    /// centre in the window as it is now (the window may not have been up when the lock was decided). `pace` is
    /// how the page will arrive (F614: the whoosh, or the quick path).
    mutating func yes(centre: CGPoint, pace: LockArrivalPace = .full) {
        guard arrival.hidden else { return }
        arrival.centre = centre
        arrival.pace = pace
        canvas = false
        arriving = true
    }

    /// The page under the lock is released: its words start `delay` seconds from now. Only after yes. On the
    /// quick path nothing waits for the map's ring: the dissolve starts as under Reduce Motion, 60 ms after yes.
    mutating func release(after delay: Double) {
        guard arrival.hidden, !canvas else { return }
        arrival.hidden = false
        arrival.delay = max(0, arrival.pace == .short ? min(delay, RMotion.Lock.reducedDelay) : delay)
    }

    /// A touch during the arrival (F614: it never gets in the way): a page still waiting for the map is released
    /// now, and whatever is left of the arrival finishes at once. Only between yes and the last part landing.
    mutating func hurry() {
        guard arriving, !arrival.hurried else { return }
        if arrival.hidden {
            arrival.hidden = false
            arrival.delay = 0
        }
        arrival.hurried = true
    }

    /// The last part has landed (the model's clock says so): a touch is only a touch again.
    mutating func landed() {
        guard !arrival.hidden else { return }
        arriving = false
    }

    /// The lock is gone (opened, signed out, or handed to the plain cover): the page under it is simply there.
    mutating func end() {
        canvas = true
        guard arrival.hidden else { return }
        arriving = false
        arrival.hidden = false
        arrival.delay = 0
    }
}

/// A page under the lock says it stages its own arrival (`rLockArrival` on its parts).
struct LockArrivalStagedKey: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) {
        value = value || nextValue()
    }
}

/// A part of the page under the lock.
enum LockArrivalRole: Equatable {
    /// A line of the thread, counted from the newest (0).
    case line(fromNewest: Int)
    /// The box, and what rests with it (the brief, the mini-player).
    case box
    case tabs
    case title
    /// The whole root, for a page that does not stage its own arrival.
    case whole

    /// F614: a piece of another tab's content (a podcast card, a goal card, the You map, a row), in the order it
    /// arrives, first 0. It is the journal's line: the same spring, the same settle from depth, 55 ms apart.
    static func piece(_ order: Int) -> LockArrivalRole {
        .line(fromNewest: order)
    }

    /// The delay after the words' release, and whether it moves (a line) or develops in place.
    var delay: Double {
        switch self {
        case let .line(fromNewest): RMotion.Lock.lineStagger * Double(min(max(fromNewest, 0), RMotion.Lock.lineStaggerCap))
        case .box, .whole: RMotion.Lock.boxDelay
        case .tabs: RMotion.Lock.tabsDelay
        case .title: RMotion.Lock.titleDelay
        }
    }
}

/// How a part looks at a progress of 0 (its start) to 1 (there). The film's numbers (scene-b1.js `model`).
struct LockArrivalLook: Equatable {
    var scale = 1.0
    var opacity = 1.0
    var blur = 0.0

    private static let startScale = 0.8 // literal-ok: F570 B1 lines settle in from 0.8
    private static let lineBlur = 7.0 // literal-ok: F570 B1 line blur
    private static let furnitureBlur = 5.0 // literal-ok: F570 B1 box, tabs, title blur
    /// A line is there in opacity two thirds of the way in.
    private static let lineOpacityRate = 1.5 // literal-ok: F570 B1
    /// A part within 0.04% of its place is in its place: the tail is finished, never left drifting (STABILITY 5).
    static let landed = 4e-4 // literal-ok: F570 B1 (STABILITY 5)

    /// The point a part scales about, as a share of its own frame: the map's centre, so a line comes straight out
    /// of the map along the camera's axis. `frame` (the part's frame in the window) is asked for only while the
    /// part is actually scaled. A part that is simply there, which is every part whenever no lock is opening,
    /// measures nothing: these parts sit on the journal's scroll path and the pager's swipe path.
    func anchor(centre: CGPoint, frame: () -> CGRect) -> UnitPoint {
        guard scale != 1 else { return .center }
        let frame = frame()
        return UnitPoint(
            x: frame.width > 0 ? (centre.x - frame.minX) / frame.width : UnitPoint.center.x,
            y: frame.height > 0 ? (centre.y - frame.minY) / frame.height : UnitPoint.center.y
        )
    }

    /// A touch's hurry (0 none, 1 done) closes what is left of a part's way, from wherever the part is: it never
    /// jumps, never goes back, and is in its place when the hurry is done whatever its own spring is doing.
    /// With no hurry the progress is passed on untouched, so an arrival nobody touches is the film's to the bit.
    static func hurried(_ progress: Double, by hurry: Double) -> Double {
        guard hurry > 0 else { return progress }
        return 1 - (1 - progress) * (1 - min(hurry, 1))
    }

    init(_ role: LockArrivalRole, progress: Double, reduceMotion: Bool) {
        let x = 1 - progress < Self.landed ? 1 : max(progress, 0)
        let seen = LockMapLayout.smoothstep(x)
        if reduceMotion {
            opacity = seen
            return
        }
        switch role {
        case .line:
            scale = Self.startScale + (1 - Self.startScale) * x
            opacity = LockMapLayout.smoothstep(x * Self.lineOpacityRate)
            blur = Self.lineBlur * (1 - seen)
        case .box, .tabs, .title:
            opacity = seen
            blur = Self.furnitureBlur * (1 - seen)
        case .whole:
            // a whole page only dissolves: a blur over the full screen is not worth its cost
            opacity = seen
        }
    }
}

extension View {
    /// This part of the page arrives with the lock's hand-off (F570). Outside a lock it is simply there.
    func rLockArrival(_ role: LockArrivalRole) -> some View {
        modifier(LockArrivalModifier(role: role))
    }

    /// The root under the lock: a page that does not stage its own parts dissolves in whole. Opacity alone, so
    /// outside a lock the root carries nothing but an opacity of 1.
    func rLockArrivalRoot() -> some View {
        modifier(LockArrivalRootModifier())
    }
}

private struct LockArrivalRootModifier: ViewModifier {
    @Environment(\.lockArrival) private var arrival
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        // the root stands in only for a page that does not stage itself
        let progress: Double = arrival.hidden && !arrival.staged ? 0 : 1
        // the quick path is the Reduce Motion arrival: one dissolve for everything, at once
        let plain = reduceMotion || arrival.pace == .short
        content
            .modifier(LockArrivalDissolve(progress: progress, hurry: arrival.hurried ? 1 : 0, reduceMotion: plain))
            // nearest the page, so a touch that also releases it puts the whole arrival on the hurry
            .animation(arrival.hidden ? nil : RMotion.lockArrivalHurry, value: arrival.hurried)
            .animation(arrival.hidden ? nil : RMotion.lockArrival(.whole, after: arrival.delay, reduceMotion: plain), value: progress)
    }
}

/// The whole page's animatable progress (and a touch's hurry), as opacity.
private struct LockArrivalDissolve: ViewModifier, Animatable {
    var progress: Double
    var hurry: Double
    let reduceMotion: Bool

    var animatableData: AnimatablePair<Double, Double> {
        get { AnimatablePair(progress, hurry) }
        set {
            progress = newValue.first
            hurry = newValue.second
        }
    }

    func body(content: Content) -> some View {
        let shown = LockArrivalLook.hurried(progress, by: hurry)
        content.opacity(LockArrivalLook(.whole, progress: shown, reduceMotion: reduceMotion).opacity)
    }
}

private struct LockArrivalModifier: ViewModifier {
    let role: LockArrivalRole
    @Environment(\.lockArrival) private var arrival
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        // a part arrives on its own only on a page that stages itself; otherwise the root dissolves the page whole
        let progress: Double = arrival.hidden && arrival.staged ? 0 : 1
        // the quick path is the Reduce Motion arrival: one dissolve for everything, at once
        let plain = reduceMotion || arrival.pace == .short
        content
            .modifier(LockArrivalEffect(
                progress: progress, hurry: arrival.hurried ? 1 : 0, role: role, centre: arrival.centre, reduceMotion: plain
            ))
            // nearest the part, so a touch that also releases it puts the whole arrival on the hurry
            .animation(arrival.hidden ? nil : RMotion.lockArrivalHurry, value: arrival.hurried)
            // hiding is at once (the lock is over it); only the arrival is animated
            .animation(arrival.hidden ? nil : RMotion.lockArrival(role, after: arrival.delay, reduceMotion: plain), value: progress)
    }
}

/// One animatable progress, and a touch's hurry beside it; the look is a pure function of the two.
private struct LockArrivalEffect: ViewModifier, Animatable {
    var progress: Double
    var hurry: Double
    let role: LockArrivalRole
    let centre: CGPoint
    let reduceMotion: Bool

    var animatableData: AnimatablePair<Double, Double> {
        get { AnimatablePair(progress, hurry) }
        set {
            progress = newValue.first
            hurry = newValue.second
        }
    }

    func body(content: Content) -> some View {
        let look = LockArrivalLook(role, progress: LockArrivalLook.hurried(progress, by: hurry), reduceMotion: reduceMotion)
        content.visualEffect { [centre] view, proxy in
            // the frame is read only while the part is scaled (`LockArrivalLook.anchor`)
            let anchor = look.anchor(centre: centre) { proxy.frame(in: .global) }
            return view
                .scaleEffect(look.scale, anchor: anchor)
                .opacity(look.opacity)
                .blur(radius: look.blur)
        }
    }
}

// MARK: - The arrival again, without the lock (F659)

extension View {
    /// F659 (founder, 4 Dec: "the podcast cards shouldn't just appear … they should zoom in. Even on swipe … every
    /// time I open the app"; then: "they should only load in once … if they swipe away and swipe back, it should not
    /// play again"): the page's staged parts play the lock's own arrival again, with no lock, once each time the app
    /// is opened: on the page's first showing (its content arriving while it is up, the first swipe or tap that
    /// brings it in). A swipe away and back keeps it still; leaving the app and coming back plays it once more.
    /// Under a real lock the lock's arrival is the one that plays.
    /// `shown`: the page is the one up. `ready`: its staged parts are drawn (the library, not the loading canvas).
    func rArrivalReplay(shown: Bool, ready: Bool) -> some View {
        modifier(ArrivalReplayModifier(shown: shown, ready: ready))
    }
}

private struct ArrivalReplayModifier: ViewModifier {
    let shown: Bool
    let ready: Bool
    @Environment(\.lockArrival) private var outer
    @Environment(\.shellPaging) private var paging
    @Environment(\.scenePhase) private var scenePhase
    /// The replay's own arrival while it has one; nil hands the parts back to the lock's.
    @State private var replay: LockArrival?
    @State private var centre = CGPoint.zero
    @State private var lockUp = false
    @State private var asks = 0
    @State private var wasAway = false
    /// It has played since the app was opened: a later showing keeps the parts where they are.
    @State private var played = false
    /// A swipe under way released the parts: unplayed again if it doesn't land here.
    @State private var swiping = false

    func body(content: Content) -> some View {
        content
            .environment(\.lockArrival, outer.hidden ? outer : (replay ?? outer))
            .onGeometryChange(for: CGPoint.self) { proxy in
                let frame = proxy.frame(in: .global)
                return CGPoint(x: frame.midX, y: frame.midY)
            } action: { centre = $0 }
            .onChange(of: outer.hidden, initial: true) { _, hidden in
                lockUp = hidden
                // the lock has the page now: its own arrival plays at yes, and is this opening's arrival
                if hidden {
                    replay = nil
                    played = shown
                }
            }
            .onChange(of: ready, initial: true) { _, ready in
                // the library came in while the page is up (the first read after sign-in, a refresh from empty);
                // off screen, it waits at its start for the swipe that brings it in
                guard ready else { return }
                if shown { play() } else { hide() }
            }
            .onChange(of: shown) { _, shown in
                if shown {
                    // the swipe landed here: its arrival is this page's for this opening
                    swiping = false
                    // a tap on the tab (no swipe to start it): the parts are still at their start
                    if replay?.hidden == true { release() }
                } else {
                    hide()
                }
            }
            .onChange(of: paging) { _, paging in
                guard !shown else { return }
                // a swipe begins: a neighbour's parts whoosh in as it slides in; if the swipe went elsewhere (or
                // back) they go back to their start, still unplayed, for the first time it really comes in
                if paging {
                    release()
                } else if swiping {
                    played = false
                    hide()
                }
                swiping = paging && played
            }
            .onChange(of: scenePhase) { _, phase in
                // back to the app on this page (a lock, if any, plays its own at yes)
                if phase == .background { wasAway = true }
                guard phase == .active, wasAway else { return }
                wasAway = false
                // a new opening of the app: the page plays once more, now if it is up, else when it is first brought in
                played = false
                guard ready else { return }
                if shown { play() } else { hide() }
            }
    }

    /// Hidden at once, off screen or under nothing: the next arrival starts from here.
    private func hide() {
        guard ready, !lockUp, !played else { return }
        withTransaction(\.disablesAnimations, true) {
            replay = LockArrival(hidden: true, delay: 0, staged: true, centre: centre)
        }
    }

    private func release() {
        guard !lockUp, replay?.hidden == true else { return }
        played = true
        replay = LockArrival(hidden: false, delay: 0, staged: true, centre: centre)
    }

    /// Hidden, then released a frame later, so the parts are drawn at their start before they whoosh in.
    private func play() {
        guard !lockUp, !played else { return }
        hide()
        asks += 1
        let ask = asks
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(RMotion.Lock.replayFrame))
            guard ask == asks else { return }
            release()
        }
    }
}
