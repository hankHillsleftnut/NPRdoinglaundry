//
//  V4Throw.swift
//  Retro Demo (DEBUG only): C3 A (7 Dec, N4.2: default A, tuned to his recording), a session page thrown closed into its tile, tuned to his 20:15
//  recording (ref-leftswipe-7dec). Drag sideways at any depth, or down at the page's top, and the page lifts under the
//  finger: a flat 1.01 lift (no shrink while held) and a lean like paper held at one corner, up to about 48°. Let go
//  past about 260 pt (or flicked past it) and it keeps the finger's own speed, x and y each on the flight spring,
//  shrinking to the tile's size and shape on its own critically damped spring, then the tile's face comes in. Let go
//  short and it springs back. The grid behind stays still and undimmed; only the page's slot is an empty wash. Up
//  always scrolls; a drag never closes while the keyboard is up. Opening runs the same springs from the tile.
//
#if DEBUG
import SwiftUI
import UIKit

/// Where a thrown page lands, and what that tile looks like (its face fades in as the page arrives).
struct V4ThrowTarget {
    var frame: CGRect
    var face: AnyView
    /// The corner the page shrinks to: a tile's corner, or (N36) the lit circle's full round.
    var radius: CGFloat = V4Look.tileRadius
}

/// The numbers C3 A runs on. M: measured from his recording; D: designed.
enum V4ThrowRule {
    /// M: the reference holds its size at 1.003–1.013 even 388 pt from home.
    static let lift: CGFloat = 1.01
    /// M: the reference leans to +53 / −35°; driven mainly by vertical travel at about 0.10° a point.
    static let tiltCap = 48.0
    static let tiltGain = 45.0
    /// M (one borderline case): still let-goes at 185–267 pt sprang back, 283 pt and more closed.
    static let commitDistance: CGFloat = 260
    /// D: how far a flick carries in the projection (a UIScrollView-like 0.25 s).
    static let projection: CGFloat = 0.25
    /// D: a sideways touch is anything within about 39° of level.
    static let sidewaysBias: CGFloat = 1.25
    /// D: the part of the speed aimed straight at the tile is capped at 14 × distance (pt/s), so a flick at a near
    /// tile can't sail past it and come back.
    static let towardCap: CGFloat = 14
    /// O: the page looks landed about 0.45 s after a throw (his recording: 475–509 ms). Kept as the latest the
    /// landing waits: the page lands when its flight springs are done, never on this clock alone.
    static let landed = 0.45
    /// D: the tile's face comes in over the last part of the shrink, from 55% to 95% of it.
    static let faceFrom: CGFloat = 0.55
    static let faceSpan: CGFloat = 0.4

    /// Who gets the touch, decided once at 8 pt: sideways at any depth, or down at the top, is the close.
    static func takesTouch(dx: CGFloat, dy: CGFloat, atTop: Bool) -> Bool {
        if abs(dx) >= sidewaysBias * abs(dy) { return true }
        return dy > 0 && atTop
    }

    /// The lean: held right of centre and pulled down, it leans clockwise, like paper held at one corner.
    static func tilt(translation t: CGSize, grip: CGPoint, size: CGSize) -> Double {
        let half = CGSize(width: max(size.width / 2, 1), height: max(size.height / 2, 1))
        let leverX = (grip.x - half.width) / half.width
        let leverY = (grip.y - half.height) / half.height
        let raw = tiltGain * (Double(t.height / half.height * leverX) - Double(t.width / half.width * leverY))
        return min(max(raw, -tiltCap), tiltCap)
    }

    static func commits(translation t: CGSize, velocity v: CGSize) -> Bool {
        let x = t.width + v.width * projection
        let y = t.height + v.height * projection
        return max(hypot(t.width, t.height), hypot(x, y)) >= commitDistance
    }

    /// The release speed with the part aimed straight at the target capped.
    static func capped(velocity v: CGVector, from: CGPoint, to: CGPoint) -> CGVector {
        let dx = to.x - from.x
        let dy = to.y - from.y
        let distance = hypot(dx, dy)
        guard distance > 0.5 else { return .zero }
        let ux = dx / distance
        let uy = dy / distance
        let toward = v.dx * ux + v.dy * uy
        let limit = towardCap * distance
        guard toward > limit else { return v }
        return CGVector(dx: v.dx - (toward - limit) * ux, dy: v.dy - (toward - limit) * uy)
    }
}

/// N46 ("more like Apple's iOS app opening animation. Research that frame by frame"): iOS's own app open, recorded
/// on the simulator and measured frame by frame (`audit-demo-6dec-films/N46-ios-open/`, `track-edges.csv`). The
/// window's width and its centre both fit one spring: omega 22 to 22.5, damping 0.96, response 0.28 s (rms 0.002),
/// 99% open in about 0.31 s (M). The home screen behind blurs (about 10 pt) and darkens to about half its light (M).
/// `-DemoOpen today|ios`; today keeps C3's 0.38 s critically damped open.
enum V4OpenLook: String {
    case today, ios
    /// N47 (founder, 7 Dec: "the effect should be a genie effect"): the page pours out of its tile and back into it
    /// (V4Genie.metal), with the ios veil behind. `-DemoOpen genie`.
    case genie
    /// N47: one critically damped move for the whole pour (designed: about macOS's half second).
    static let genieMove: Animation = .spring(response: 0.46, dampingFraction: 1)
    static var veils: Bool { current == .ios || current == .genie }
    static let current = Self(rawValue: UserDefaults.standard.string(forKey: "DemoOpen") ?? "") ?? .today
    /// M: the fitted spring (response 0.28 s, damping 0.96).
    static let spring: Animation = .spring(response: 0.28, dampingFraction: 0.96)
    /// M: the wallpaper's light fell from 36 to 19 (about 47%) in dark. Light: D, a softer 18% so the cream grid
    /// doesn't go grey.
    static let dimDark = 0.45
    static let dimLight = 0.18
}

/// The page on its own layer over the grid: it follows the finger, flies into its tile, or springs back.
struct V4ThrowHost<Content: View>: View {
    /// Where the page opened from, and where it lands. Read at opening, and again the moment it closes (S1 A: a
    /// session that was saved lands in a new tile, not the card it opened from).
    let target: () -> V4ThrowTarget
    /// Called once as the page starts home, before the landing spot is read (S1 A: the grid makes room).
    var closing: () -> Void = {}
    /// Set to true to fly the page home from rest (the grid button, stop).
    @Binding var closeNow: Bool
    /// Called if a throw home is caught mid-flight (B3): the page is his again, so the save it started is undone.
    var caught: () -> Void = {}
    /// Called once the page has landed in its tile.
    let landed: () -> Void
    @ViewBuilder let content: (_ lifted: Bool, _ atTop: Binding<Bool>) -> Content

    /// The page's centre, from its home (the middle of the screen). Kept as an offset so the keyboard can resize the
    /// page without moving it.
    @State private var dx: CGFloat = 0
    @State private var dy: CGFloat = 0
    @State private var full: CGSize = .zero
    /// 0: the full page; 1: the tile's size and shape.
    @State private var shrink: CGFloat = 1
    @State private var tilt = 0.0
    @State private var lift: CGFloat = 1
    @State private var lifted = false
    @State private var flying = false
    @State private var atTop = true
    @State private var keyboardUp = false
    /// N23 `host`: the keyboard's height over the page. The host no longer shrinks with the keyboard (its size, the
    /// card's frame and its clip changed a frame apart from what's inside, so the wells' faces jumped ahead of their
    /// glyphs); the page's bottom safe area grows by this instead, with the keyboard's own curve.
    @State private var keyboardHeight: CGFloat = 0
    /// Decided at 8 pt for the whole touch: nil not yet, true the close has it, false the page scrolls.
    @State private var owns: Bool?
    @State private var grip: CGPoint = .zero
    @State private var landings = 0
    @State private var spot: V4ThrowTarget?
    /// Landed: the card is drawn no more, in the same frame the grid shows its tile, so the cover's own system
    /// dismissal (which slides down even with animations off) carries nothing across the grid.
    @State private var gone = false
    /// Reduce Motion: the page cross-fades in and out where it rests instead of flying (motion-system §8).
    @State private var appear: Double = 1
    /// Something is moving (the open, a throw, a spring back), so a touch catches it where it is (B3).
    @State private var moving = false
    /// A flight a touch may catch: the open, a spring back, a throw. A button's close (grid, stop, the quiet stop)
    /// is his decision already, so it isn't caught.
    @State private var catchable = true
    /// Each flight's own number, so a caught flight's late completion does nothing.
    @State private var flight = 0
    /// Where the page was when the touch took it; the finger moves it from there.
    @State private var base: CGPoint = .zero
    @State private var probe = V4ThrowProbe()
    /// N46 (`-DemoOpen ios`): the grid behind blurs and dims as the page opens, as the home screen does under an
    /// app opening. Only the open drives it; once the page covers the screen it drops (unseen), so drags and the
    /// throw home keep C3's clear grid.
    @State private var veil: CGFloat = 0
    /// N47 genie: a still of the page while it pours (nil the rest of the time), how far into the tile it is
    /// (0 open, 1 in the tile), and the live page hidden under it.
    @State private var genie: UIImage?
    @State private var genieG: CGFloat = 0
    @State private var genieHidden = false
    @State private var hostBox = V4HostBox()
    @Environment(\.colorScheme) private var veilScheme
    @GestureState private var touching = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            Group {
                if V4Corner.one {
                    // N28 (76 A): one card geometry per frame, see V4ThrowCardGeometry
                    oneMoveCard(size)
                } else {
                    card(size)
                        .modifier(V4ThrowProbeEffect(dx: dx, dy: dy, shrink: shrink, tilt: tilt, probe: probe))
                        .position(x: size.width / 2 + dx, y: size.height / 2 + dy)
                }
            }
                .background { openVeil }
                .overlay {
                    // N47: the tile's face holds its place while the still of the page is taken
                    if genie == nil, genieHidden, let spot {
                        spot.face
                            .frame(width: spot.frame.width, height: spot.frame.height)
                            .clipShape(RShape.rect(V4Look.tileRadius))
                            .position(x: spot.frame.midX, y: spot.frame.midY)
                            .allowsHitTesting(false)
                    }
                    if let genie, let spot {
                        Image(uiImage: genie)
                            .resizable()
                            .frame(width: size.width, height: size.height)
                            .clipShape(RShape.rect(Self.screenRadius))
                            .modifier(V4GenieEffect(g: genieG, size: size, tile: spot.frame, face: spot.face))
                            .allowsHitTesting(false)
                    }
                }
                .onAppear { open(in: size) }
                .onChange(of: size) { _, now in full = now }
        }
        // the page runs edge to edge; the keyboard still lifts it (T1). N23 `host`: by keyboardHeight, not by the size
        .ignoresSafeArea(V4BarMove.current == .host ? [.container, .keyboard] : .container)
        .onChange(of: closeNow) { _, now in
            if now { fly(velocity: .zero, byButton: true) }
        }
        // D1: a touch the system took (home, a call, Control Center, an edge swipe) never ends; put the page down
        .onChange(of: touching) { _, now in
            if !now, owns == true, !flying { back(); owns = nil }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active, owns == true, !flying { back(); owns = nil }
        }
        // VoiceOver's scrub closes the page the way the grid button does (E1)
        .accessibilityAction(.escape) { closeNow = true }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in keyboardUp = true }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in keyboardUp = false }
        .onReceive(NotificationCenter.default.publisher(for: V4BarMove.keyboardComing)) { _ in
            // the last keyboard's height, so the lift starts with the ask and leads the keys (the first time, the
            // keyboard's own notice starts it)
            guard keyboardHeight == 0 else { return }
            // before any keyboard has been up: the usual share of the screen (the keyboard's notice then corrects it)
            let height = Self.lastKeyboard > 0 ? Self.lastKeyboard : (Self.windowSize?.height ?? 0) * V4Look.keyboardShare
            withAnimation(reduceMotion ? nil : V4Look.keyboardMove) { keyboardHeight = height }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { note in
            guard V4BarMove.current == .host, let end = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
            let height = max(0, (Self.windowSize?.height ?? end.maxY) - end.minY)
            if height > 0 { Self.lastKeyboard = height }
            guard height != keyboardHeight else { return }
            // the keyboard's own move, measured from the film (its top: 19% of the way at 23 ms, 64% at 83 ms, 93% at
            // 178 ms), which SwiftUI carries through every layer of the page at once
            withAnimation(reduceMotion ? nil : V4Look.keyboardMove) { keyboardHeight = height }
        }
        .sensoryFeedback(RHaptic.sheetSnap, trigger: landings)
    }

    // MARK: The card: the page at its own size, cropped from the top to the tile's shape, then scaled

    private func card(_ full: CGSize) -> some View {
        let target = spot ?? target()
        let scale = Self.lerp(1, target.frame.width / max(full.width, 1), shrink)
        // the crop, in the page's own points: the tile's shape at the page's width
        let tileHeight = target.frame.height * (full.width / max(target.frame.width, 1))
        let cropHeight = Self.lerp(full.height, tileHeight, shrink)
        let radius = Self.lerp(Self.screenRadius, target.radius * full.width / max(target.frame.width, 1), shrink)
        let insets = Self.windowInsets
        return content(lifted, $atTop)
            // the page's own safe area, given back inside the edge-to-edge card
            .safeAreaPadding(.top, insets.top)
            .safeAreaPadding(.bottom, V4BarMove.current == .host ? max(keyboardHeight, insets.bottom) : (keyboardUp ? 0 : insets.bottom))
            .environment(\.v4KeyboardHeight, V4BarMove.current == .host ? keyboardHeight : 0)
            .frame(width: full.width, height: full.height)
            // in flight the page's own controls rest; the card itself still takes a touch, to be caught
            .allowsHitTesting(!flying && !moving)
            .overlay(alignment: .top) {
                // the tile's face comes in as the page arrives: its picture and caption last
                target.face
                    .frame(width: target.frame.width, height: target.frame.height)
                    .scaleEffect(full.width / max(target.frame.width, 1), anchor: .topLeading)
                    .frame(width: full.width, height: tileHeight, alignment: .topLeading)
                    .opacity(Double(Self.smoothstep((shrink - V4ThrowRule.faceFrom) / V4ThrowRule.faceSpan)))
                    .allowsHitTesting(false)
            }
            .frame(width: full.width, height: cropHeight, alignment: .top)
            .clipShape(RShape.rect(radius))
            .contentShape(RShape.rect(radius))
            // held or flying, the page is lifted one level off the grid (surfaces.md rule 1: dragging lifts one level)
            .background { RBoxShadows(layers: RElevation.tierOverlay, radius: radius).opacity(lifted || flying ? 1 : 0) }
            .scaleEffect(scale * lift)
            .rotationEffect(.degrees(tilt))
            .simultaneousGesture(drag(full))
            .opacity(gone ? 0 : appear)
    }

    /// N28 (76 A): "fit onto the screen in one smooth move". Measured in the film, today's open lifts the words to
    /// 117 pt the moment the card's top enters the status bar, then they creep down to 126 over 0.35 s. The page's
    /// layout followed where the card was drawn; here it is hosted apart and drawn with one geometry per frame.
    private func oneMoveCard(_ full: CGSize) -> some View {
        let target = spot ?? target()
        let insets = Self.windowInsets
        // N28: the page is hosted with no safe area of its own from the window. In flight the page's scroll view
        // took the window's top inset by where the card was *drawn*: the moment the card's top crossed into the
        // status bar it reached 60 pt up, then crept back as the card settled ("up, then down", today as well).
        // Here the page gets only the fixed insets below, so it lays out the same in flight as at rest.
        return V4NoWindowSafeArea(
            content(lifted, $atTop)
                .safeAreaPadding(.top, insets.top)
                .safeAreaPadding(.bottom, V4BarMove.current == .host ? max(keyboardHeight, insets.bottom) : (keyboardUp ? 0 : insets.bottom))
                .environment(\.v4KeyboardHeight, V4BarMove.current == .host ? keyboardHeight : 0),
            box: hostBox
        )
            .frame(width: full.width, height: full.height)
            // in flight the page's controls rest under a clear shield (a touch on it still catches the card)
            .overlay { if flying || moving { Color.clear.contentShape(Rectangle()) } }
            .modifier(V4ThrowCardGeometry(dx: dx, dy: dy, shrink: shrink, tilt: tilt, full: full, tile: target.frame.size, tileRadius: target.radius,
                                          face: target.face, raised: lifted || flying, lift: lift, probe: probe))
            .simultaneousGesture(drag(full))
            .opacity(gone || genieHidden ? 0 : appear)
    }

    // MARK: The touch

    private func drag(_ full: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 8, coordinateSpace: .global)
            .updating($touching) { _, state, _ in state = true }
            .onChanged { value in
                if owns == nil {
                    let t = value.translation
                    // B3: a touch on a page in motion catches it, whichever way it goes
                    let catching = (moving || flying) && catchable
                    owns = !keyboardUp && (catching || (!flying && V4ThrowRule.takesTouch(dx: t.width, dy: t.height, atTop: atTop)))
                    if owns == true {
                        if catching { catchHere() }
                        base = CGPoint(x: dx, y: dy)
                        grip = value.startLocation
                        withAnimation(reduceMotion ? nil : RMotion.snappy) { lifted = true; lift = V4ThrowRule.lift }
                    }
                }
                guard owns == true, !flying else { return }
                let t = value.translation
                dx = base.x + t.width
                dy = base.y + t.height
                tilt = reduceMotion ? 0 : V4ThrowRule.tilt(translation: CGSize(width: dx, height: dy), grip: grip, size: full)
            }
            .onEnded { value in
                defer { owns = nil }
                guard owns == true else { return }
                let from = CGSize(width: dx, height: dy)
                if V4ThrowRule.commits(translation: from, velocity: value.velocity) {
                    fly(velocity: CGVector(dx: value.velocity.width, dy: value.velocity.height))
                } else {
                    back()
                }
            }
    }

    // MARK: Flights

    private func open(in size: CGSize) {
        full = size
        let target = target()
        spot = target
        flight += 1
        catchable = true
        if reduceMotion {
            // a cross-fade where the page rests, not a flight (motion-system §8)
            Self.still { dx = 0; dy = 0; shrink = 0; appear = 0 }
            withAnimation(RMotion.standard(RNumber.motionDurationFast)) { appear = 1 }
            return
        }
        if V4OpenLook.current == .genie, V4Corner.one {
            openGenie()
            return
        }
        dx = target.frame.midX - size.width / 2
        dy = target.frame.midY - size.height / 2
        shrink = 1
        moving = true
        let id = flight
        // N28 (76 A): "fit onto the screen in one smooth move", not up and then down. Today the place rides a
        // bouncy flight (0.84) that overshoots past rest while the size settles faster; under 76 A the place and
        // the size share the size's critically damped spring, so every edge travels one way and stops.
        let ios = V4OpenLook.veils
        let ride = ios ? V4OpenLook.spring : V4Corner.one ? RMotion.throwShrink : RMotion.throwFlight
        let grow = ios ? V4OpenLook.spring : RMotion.throwShrink
        withAnimation(ride) { dx = 0 }
        withAnimation(ride) { dy = 0 }
        if ios {
            veil = 0
            withAnimation(V4OpenLook.spring) { veil = 1 }
        }
        withAnimation(grow, completionCriteria: .logicallyComplete) { shrink = 0 } completion: {
            if id == flight { moving = false }
            if id == flight { veil = 0 }
        }
        // N41 (found while filming): the spring's logical end comes long after the page looks open, and the bar
        // ignored taps until then. The page takes touches once it is in place to the eye (0.35 s).
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))
            if id == flight { moving = false }
        }
    }

    /// N47: the page is laid out open but hidden, a still of it is taken, and the still pours out of the tile.
    private func openGenie() {
        let id = flight
        Self.still { dx = 0; dy = 0; shrink = 0; appear = 1; genieHidden = true }
        moving = true
        Task { @MainActor in
            // two frames for the hidden page to lay out at its full size (and the shader ready)
            await V4GenieEffect.warm()
            try? await Task.sleep(for: .milliseconds(34))
            guard id == flight, let shot = hostBox.snapshot() else {
                if id == flight { genieHidden = false; moving = false }
                return
            }
            Self.still { genie = shot; genieG = 1; veil = 0 }
            withAnimation(V4OpenLook.spring) { veil = 1 }
            withAnimation(V4OpenLook.genieMove, completionCriteria: .removed) { genieG = 0 } completion: {
                guard id == flight else { return }
                Self.still { genieHidden = false; genie = nil; veil = 0 }
                moving = false
            }
        }
    }

    /// N47: a still of the page as it is, poured into its tile; the live page is hidden under it.
    private func closeGenie() -> Bool {
        guard V4OpenLook.current == .genie, V4Corner.one, !reduceMotion, let shot = hostBox.snapshot(afterUpdates: false) else {
            return false
        }
        flight += 1
        let id = flight
        Self.still { genie = shot; genieG = 0; genieHidden = true; veil = 1 }
        withAnimation(V4OpenLook.genieMove) { veil = 0 }
        withAnimation(V4OpenLook.genieMove, completionCriteria: .logicallyComplete) { genieG = 1 } completion: {
            guard id == flight else { return }
            land(id)
            Self.still { genie = nil; genieHidden = false }
        }
        return true
    }

    /// N46: the grid under the opening page, blurred and dimmed by how far the open has come.
    @ViewBuilder private var openVeil: some View {
        if V4OpenLook.veils {
            ZStack {
                Rectangle().fill(.ultraThinMaterial)
                Color.black.opacity(veilScheme == .dark ? V4OpenLook.dimDark : V4OpenLook.dimLight)
            }
            .opacity(Double(veil))
            .ignoresSafeArea()
            .allowsHitTesting(false)
        }
    }

    /// Into the tile from where it is, at the finger's own speed (A: no coast; v0 is the finger's true last speed).
    private func fly(velocity: CGVector, byButton: Bool = false) {
        guard !flying else { return }
        flying = true
        // B6: a close that comes during a drag ends the drag; the finger no longer moves the page
        if owns == true { owns = false }
        catchable = !byButton
        lifted = true
        closing()
        let target = target()
        spot = target
        // S1 A: stop can be pressed while typing. The keyboard goes down as the page leaves, and the page grows back
        // to the window's height under it, so the landing is measured from the window's middle, not today's height.
        if keyboardUp { V4SessionPage.lowerKeyboard() }
        if byButton, closeGenie() { return }
        let window = Self.windowSize ?? full
        let to = CGPoint(x: target.frame.midX - window.width / 2, y: target.frame.midY - window.height / 2)
        let v = V4ThrowRule.capped(velocity: velocity, from: CGPoint(x: dx, y: dy), to: to)
        flight += 1
        let id = flight
        if reduceMotion {
            // the page fades out where it is; the tile is there under it
            withAnimation(RMotion.standard(RNumber.motionDurationFast), completionCriteria: .logicallyComplete) { appear = 0 } completion: {
                land(id)
            }
            return
        }
        // lands when the springs are done: x, y and the shrink (no snap on a fixed clock)
        var left = 3
        let done = { left -= 1; if left == 0 { land(id) } }
        withAnimation(Self.flight(velocity: v.dx, distance: to.x - dx), completionCriteria: .logicallyComplete, { dx = to.x }, completion: done)
        withAnimation(Self.flight(velocity: v.dy, distance: to.y - dy), completionCriteria: .logicallyComplete, { dy = to.y }, completion: done)
        withAnimation(RMotion.throwShrink, completionCriteria: .logicallyComplete, { shrink = 1; lift = 1 }, completion: done)
        withAnimation(RMotion.throwFlight) { tilt = 0 }
    }

    private func land(_ id: Int) {
        guard id == flight, flying else { return }
        landings += 1
        Self.still { gone = true }
        landed()
    }

    /// B3: the touch takes the page where it is drawn this frame; the flight it was on is over.
    private func catchHere() {
        flight += 1
        Self.still {
            dx = probe.dx
            dy = probe.dy
            shrink = probe.shrink
            tilt = probe.tilt
        }
        moving = false
        if flying {
            flying = false
            caught()
        }
    }

    private func back() {
        flight += 1
        let id = flight
        if reduceMotion {
            Self.still { dx = 0; dy = 0; shrink = 0; tilt = 0; lift = 1; lifted = false }
            return
        }
        moving = true
        withAnimation(RMotion.throwCancel, completionCriteria: .logicallyComplete) {
            dx = 0
            dy = 0
            shrink = 0
            tilt = 0
            lift = 1
            lifted = false
        } completion: {
            if id == flight { moving = false }
        }
    }

    /// N23: the last keyboard's height (0 until one has been up).
    @MainActor static var lastKeyboard: CGFloat {
        get { V4KeyboardMemory.height }
        set { V4KeyboardMemory.height = newValue }
    }

    static func still(_ change: () -> Void) {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction, change)
    }

    /// The flight spring on one axis, starting at the finger's speed on that axis.
    static func flight(velocity: CGFloat, distance: CGFloat) -> Animation {
        RMotion.throwFlightReleased(velocity: abs(distance) > 0.5 ? Double(velocity / distance) : 0)
    }

    // MARK: Helpers

    /// The window's own safe area (the host runs edge to edge, so it can't read it from SwiftUI).
    static var windowInsets: UIEdgeInsets {
        UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first?.safeAreaInsets ?? .zero
    }

    /// The window's own size (the page's full height, whatever the keyboard is doing).
    static var windowSize: CGSize? {
        UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first?.bounds.size
    }

    /// The phone's own corner, so a page at rest is the screen's shape.
    static var screenRadius: CGFloat { 55 } // literal-ok: the device's display corner (iPhone 16/17 Pro), not a design value
    static func lerp(_ a: CGFloat, _ b: CGFloat, _ t: CGFloat) -> CGFloat { a + (b - a) * t }
    static func smoothstep(_ t: CGFloat) -> CGFloat {
        let x = min(max(t, 0), 1)
        return x * x * (3 - 2 * x)
    }
}

/// Where the card is drawn this frame (the springs' own in-between values), so a touch can catch it there.
final class V4ThrowProbe {
    var dx: CGFloat = 0
    var dy: CGFloat = 0
    var shrink: CGFloat = 0
    var tilt = 0.0
}

/// N28 (76 A): the card's whole geometry from one set of in-between values. SwiftUI calls this body every frame with
/// the animated dx, dy, shrink and tilt, so the crop, the corner, the scale and the place are computed together and
/// can't drift apart (today they are separate modifiers that each interpolate on their own). It also fills the probe.
private struct V4ThrowCardGeometry: ViewModifier, Animatable {
    var dx: CGFloat
    var dy: CGFloat
    var shrink: CGFloat
    var tilt: Double
    let full: CGSize
    let tile: CGSize
    let tileRadius: CGFloat
    let face: AnyView
    let raised: Bool
    let lift: CGFloat
    let probe: V4ThrowProbe

    var animatableData: AnimatablePair<AnimatablePair<CGFloat, CGFloat>, AnimatablePair<CGFloat, Double>> {
        get { AnimatablePair(AnimatablePair(dx, dy), AnimatablePair(shrink, tilt)) }
        set {
            dx = newValue.first.first
            dy = newValue.first.second
            shrink = newValue.second.first
            tilt = newValue.second.second
        }
    }

    func body(content: Content) -> some View {
        probe.dx = dx
        probe.dy = dy
        probe.shrink = shrink
        probe.tilt = tilt
        let across = full.width / max(tile.width, 1)
        let scale = V4ThrowHost<EmptyView>.lerp(1, 1 / across, shrink)
        let tileHeight = tile.height * across
        let cropHeight = V4ThrowHost<EmptyView>.lerp(full.height, tileHeight, shrink)
        let radius = V4ThrowHost<EmptyView>.lerp(V4ThrowHost<EmptyView>.screenRadius, tileRadius * across, shrink)
        return content
            .overlay(alignment: .top) {
                face
                    .frame(width: tile.width, height: tile.height)
                    .scaleEffect(across, anchor: .topLeading)
                    .frame(width: full.width, height: tileHeight, alignment: .topLeading)
                    .opacity(Double(V4ThrowHost<EmptyView>.smoothstep((shrink - V4ThrowRule.faceFrom) / V4ThrowRule.faceSpan)))
                    .allowsHitTesting(false)
            }
            // the crop is a mask and the move is drawn, so the page is laid out once at the screen's size
            .mask(alignment: .top) { RShape.rect(radius).frame(height: cropHeight) }
            .contentShape(Path(roundedRect: CGRect(x: 0, y: 0, width: full.width, height: cropHeight), cornerRadius: radius, style: .continuous))
            .background(alignment: .top) {
                RBoxShadows(layers: RElevation.tierOverlay, radius: radius).opacity(raised ? 1 : 0).frame(height: cropHeight)
            }
            // drawn moves only (visualEffect): nothing here changes layout
            .visualEffect { [tilt, scale, lift, dx, dy, cropHeight, full] view, _ in
                view
                    .rotationEffect(.degrees(tilt), anchor: UnitPoint(x: 0.5, y: cropHeight / 2 / max(full.height, 1)))
                    // the crop's centre lands where today's card centre does: (middle + dx, middle + dy)
                    .scaleEffect(scale * lift, anchor: .topLeading)
                    .offset(x: full.width / 2 + dx - full.width / 2 * scale * lift,
                            y: full.height / 2 + dy - cropHeight / 2 * scale * lift)
            }
            .position(x: full.width / 2, y: full.height / 2)
    }
}

/// Reads the animated values as SwiftUI draws them and leaves them in the probe. It changes nothing on screen.
private struct V4ThrowProbeEffect: ViewModifier, Animatable {
    var dx: CGFloat
    var dy: CGFloat
    var shrink: CGFloat
    var tilt: Double
    let probe: V4ThrowProbe

    var animatableData: AnimatablePair<AnimatablePair<CGFloat, CGFloat>, AnimatablePair<CGFloat, Double>> {
        get { AnimatablePair(AnimatablePair(dx, dy), AnimatablePair(shrink, tilt)) }
        set {
            dx = newValue.first.first
            dy = newValue.first.second
            shrink = newValue.second.first
            tilt = newValue.second.second
        }
    }

    func body(content: Content) -> some View {
        probe.dx = dx
        probe.dy = dy
        probe.shrink = shrink
        probe.tilt = tilt
        return content
    }
}
#endif


/// N23 `host`: the keyboard's height over the page, for what runs past the safe area (the paper under the bar).
extension EnvironmentValues {
    @Entry var v4KeyboardHeight: CGFloat = 0
}

/// N28 (76 A): hosts a view with no safe area from the window (`safeAreaRegions = []`), so where the view is drawn
/// (scaled, moved) never changes how it lays out. The view brings its own insets with `safeAreaPadding`.
struct V4NoWindowSafeArea<Content: View>: UIViewControllerRepresentable {
    let content: Content
    var box: V4HostBox?
    init(_ content: Content, box: V4HostBox? = nil) {
        self.content = content
        self.box = box
    }

    func makeUIViewController(context: Context) -> UIHostingController<Content> {
        let host = UIHostingController(rootView: content)
        host.safeAreaRegions = []
        host.view.backgroundColor = .clear
        box?.view = host.view
        return host
    }

    func updateUIViewController(_ host: UIHostingController<Content>, context: Context) {
        host.rootView = content
    }
}

/// N23: the last keyboard's height, kept across pages (a generic host can't hold a static).
@MainActor enum V4KeyboardMemory {
    static var height: CGFloat = 0
}



/// N47 genie: holds the page's own view, so a still of it can be taken (a shader can't draw UIKit views live).
@MainActor final class V4HostBox {
    weak var view: UIView?

    func snapshot(afterUpdates: Bool = true) -> UIImage? {
        guard let view, view.bounds.width > 0, view.bounds.height > 0 else { return nil }
        let format = UIGraphicsImageRendererFormat(for: view.traitCollection)
        return UIGraphicsImageRenderer(bounds: view.bounds, format: format).image { _ in
            view.drawHierarchy(in: view.bounds, afterScreenUpdates: afterUpdates)
        }
    }
}

/// N47 genie: the still poured by V4Genie.metal at progress `g`, the tile's face coming in over the last 30%.
struct V4GenieEffect: ViewModifier, Animatable {
    var g: CGFloat
    let size: CGSize
    let tile: CGRect
    let face: AnyView

    var animatableData: CGFloat {
        get { g }
        set { g = newValue }
    }

    /// Compiles the shader ahead of the first pour, so the first open doesn't wait on it.
    static func warm() async {
        _ = try? await ShaderLibrary.v4Genie(.float2(CGSize(width: 1, height: 1)), .float4(0, 0, 0, 0), .float(0), .float(0)).compile(as: .layerEffect)
    }

    func body(content: Content) -> some View {
        // the shader works with the tile below the far edge: a tile in the top half is mirrored
        let flip = tile.midY < size.height / 2
        let worked = flip
            ? CGRect(x: tile.minX, y: size.height - tile.maxY, width: tile.width, height: tile.height)
            : tile
        let t = min(max((g - 0.7) / 0.3, 0), 1) // literal-ok: N47 face timing
        let faceIn = t * t * (3 - 2 * t) // literal-ok: smoothstep
        return content
            .layerEffect(
                ShaderLibrary.v4Genie(
                    .float2(size), .float4(worked.minX, worked.minY, worked.maxX, worked.maxY),
                    .float(g), .float(flip ? 1 : 0)
                ),
                maxSampleOffset: size
            )
            .overlay(alignment: .topLeading) {
                face
                    .frame(width: tile.width, height: tile.height)
                    .clipShape(RShape.rect(V4Look.tileRadius))
                    .offset(x: tile.minX, y: tile.minY)
                    .opacity(Double(faceIn))
            }
    }
}
