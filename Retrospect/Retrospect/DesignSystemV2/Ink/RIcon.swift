//
//  RIcon.swift
//  Every icon in the app as liquid ink (F133, F148, PLAN.md §3). At rest an icon is a plain vector path:
//  no shader, no clock, no cost, the same as a row of SF Symbols. While it changes it is drawn by the ink
//  shader (RInk.metal), one step of its baked track per display frame, driven by the display link: the
//  only driver measured to step at a true 120 Hz on the phone with 60 icons at once and no hitch (SPIKE.md,
//  F202). When the motion ends the path takes over again, at the same shape.
//
//  What moves when (PLAN.md §2):
//  - `glyph` changes: the pair's track if there is one (play to pause, mic to send...), otherwise a 140 ms
//    cross-fade. A change mid-motion turns round from where the ink is.
//  - `act` changes: the control was used, the icon plays its act once.
//  - `weight` becomes `.selected`: a tab comes alive (F166) and settles at the selected stroke; leaving it,
//    the stroke eases back and nothing else moves.
//  - `arrives`: plays the icon's arrival once, when it first appears.
//  - `ambient`: the listening mic, the only icon that moves on its own (D7). Off in Low Power Mode.
//  - `progress`: a finger or a value drives the track by hand.
//  Reduce Motion: every change is a 140 ms cross-fade between stills; no track plays; ambient is off.
//  Always hidden from VoiceOver, like RSymbol: the label belongs to the control.
//
import QuartzCore
import SwiftUI

/// Stroke weights for icons. The weight in points follows the frame (PLAN.md X8): 1.5 at 16 and below,
/// 1.75 at 24, between them in proportion; a selected tab draws at 2.0. Bold Text adds 0.25.
enum RIconWeight: Equatable {
    case regular, medium, semibold, selected

    init(_ weight: Font.Weight) {
        switch weight {
        case .medium: self = .medium
        case .semibold, .bold, .heavy, .black: self = .semibold
        default: self = .regular
        }
    }

    /// Stroke in points at a frame size (literal-ok: the stroke-by-size rule of PLAN.md X8, in points).
    func points(at size: CGFloat, boldText: Bool) -> CGFloat {
        let base: CGFloat = 1.5 + 0.25 * min(max((size - 16) / 8, 0), 1)
        let extra: CGFloat = switch self {
        case .regular: 0
        case .medium: 0.125
        case .semibold: 0.3125
        case .selected: 2.0 - base
        }
        return base + extra + (boldText ? 0.25 : 0)
    }
}

struct RIcon: View {
    let glyph: RGlyph
    var size: CGFloat = RDimension.sizeIconDefault
    var tint: Color = RColor.iconDefault
    var weight: RIconWeight = .regular
    /// When this value changes, the icon plays its act once (the control was used).
    var act: AnyHashable?
    /// A new tab contact replays selection independently of its resting weight.
    var selectionAct: AnyHashable?
    /// Play the arrival once when the icon first appears (a status, an empty mark, the privacy lock).
    var arrives = false
    /// The listening mic's ambient motion, while true.
    var ambient = false
    /// Drive the icon's track by hand, from 0 (rest) to 1.
    var progress: Double?
    /// One frame of one track, held still (the design lab's film strips).
    var filmFrame: (track: RInkTrack, progress: Double)?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.legibilityWeight) private var legibilityWeight
    @Environment(\.displayScale) private var displayScale
    @State private var player = RInkPlayer()

    init(
        _ glyph: RGlyph,
        size: CGFloat = RDimension.sizeIconDefault,
        tint: Color = RColor.iconDefault,
        weight: RIconWeight = .regular,
        act: AnyHashable? = nil,
        selectionAct: AnyHashable? = nil,
        arrives: Bool = false,
        ambient: Bool = false,
        progress: Double? = nil,
        filmFrame: (track: RInkTrack, progress: Double)? = nil
    ) {
        self.glyph = glyph
        self.size = size
        self.tint = tint
        self.weight = weight
        self.act = act
        self.selectionAct = selectionAct
        self.arrives = arrives
        self.ambient = ambient
        self.progress = progress
        self.filmFrame = filmFrame
    }

    var body: some View {
        content
            .frame(width: size, height: size)
            .accessibilityHidden(true)
            .onAppear {
                player.settings(reduceMotion: reduceMotion, lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled)
                player.appear(glyph: glyph.rawValue, selected: weight == .selected)
                if arrives {
                    player.arrive(glyph.rawValue, reduceMotion: reduceMotion)
                }
                if ambient {
                    player.ambient(glyph.rawValue, on: true, reduceMotion: reduceMotion)
                }
            }
            .onDisappear { player.stop() }
            .onChange(of: glyph) { old, new in
                player.change(from: old.rawValue, to: new.rawValue, reduceMotion: reduceMotion)
            }
            .onChange(of: weight) { _, new in
                guard selectionAct == nil else { return }
                player.select(glyph.rawValue, selected: new == .selected, reduceMotion: reduceMotion)
            }
            .onChange(of: selectionAct) { _, contact in
                guard contact != nil else { return }
                player.select(glyph.rawValue, selected: weight == .selected, reduceMotion: reduceMotion, replay: true)
            }
            .onChange(of: act) {
                player.act(glyph.rawValue, reduceMotion: reduceMotion)
            }
            .onChange(of: ambient) { _, on in
                player.ambient(glyph.rawValue, on: on, reduceMotion: reduceMotion)
            }
            .onChange(of: reduceMotion) { _, reduced in
                player.settings(reduceMotion: reduced, lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled)
            }
            .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange).receive(on: RunLoop.main)) { _ in
                player.settings(reduceMotion: reduceMotion, lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled)
            }
    }

    @ViewBuilder private var content: some View {
        if let film = player.film {
            filmDrawing(film.film.frame(at: film.progress), selected: film.selected)
        } else if let filmFrame {
            ink(filmFrame.track.step(at: filmFrame.progress), weighted: filmFrame.track.weighted)
        } else if let progress, progress > 0.0005, !RInkFilms.covers(glyph.rawValue), let track = RInkStore.motion(glyph.rawValue, .drive) {
            ink(track.step(at: progress), weighted: track.weighted)
        } else if let frame = player.frame {
            ink(frame.track.step(at: frame.progress), weighted: frame.track.weighted)
        } else if let fade = player.fade {
            ZStack {
                still(fade.from, selected: fade.selected).opacity(1 - fade.amount)
                still(fade.to, selected: fade.selected).opacity(fade.amount)
            }
        } else if arrives, !player.arrived, !reduceMotion, let film = RInkFilms.motion(glyph.rawValue, .arrive) {
            // the first frame before the arrival starts: the film's first frame, never the finished still
            filmDrawing(film.frame(at: 0), selected: false)
        } else if arrives, !player.arrived, !reduceMotion, !RInkFilms.covers(glyph.rawValue), let track = RInkStore.motion(glyph.rawValue, .arrive) {
            // the first frame before the arrival starts: its first step, never the finished still
            ink(track.step(at: 0), weighted: false)
        } else {
            still(player.rest ?? glyph.rawValue, selected: player.restSelected ?? (weight == .selected))
        }
    }

    // MARK: drawing

    private func strokeUnits(selected: Bool) -> CGFloat {
        let resting = selected ? .selected : (weight == .selected ? .regular : weight)
        let points = resting.points(at: size, boldText: legibilityWeight == .bold)
        return max(RInkMetrics.drawnStroke, points * RInkMetrics.grid / size)
    }

    /// The still outline, thickened to the stroke this size and weight want (the outline is drawn at 1.75 of
    /// the 24 grid; a stroke of the difference round its edge is exactly the shader's `grow`).
    @ViewBuilder private func still(_ icon: String?, selected: Bool) -> some View {
        if let icon, let frame = RInkFilms.still(icon) {
            filmDrawing(frame, selected: selected)
        } else if let icon, let path = RInkStore.still(icon) {
            let scale = size / RInkMetrics.grid
            let outline = path.applying(CGAffineTransform(scaleX: scale, y: scale))
            let edge = (strokeUnits(selected: selected) - RInkMetrics.drawnStroke) * scale
            ZStack {
                outline.fill(tint, style: FillStyle(eoFill: true))
                if edge > 0.01 {
                    outline.stroke(tint, style: StrokeStyle(lineWidth: edge, lineCap: .round, lineJoin: .round))
                }
            }
            .frame(width: size, height: size)
        } else {
            Color.clear.frame(width: size, height: size)
        }
    }

    /// A new drawing or one frame of a film (RInkFilms): the exact filmed geometry, at this size and weight.
    private func filmDrawing(_ frame: RInkFilmFrame, selected: Bool) -> some View {
        let stroke = strokeUnits(selected: selected)
        let tint = tint
        let size = size
        return Canvas(opaque: false, rendersAsynchronously: false) { context, _ in
            frame.draw(in: &context, size: size, stroke: stroke, tint: tint)
        }
        .frame(width: size, height: size)
    }

    /// One step of a track through the ink shader, on a square a little larger than the frame so a motion
    /// can reach past it.
    @ViewBuilder private func ink(_ step: RInkStep, weighted: Bool) -> some View {
        if step.prims.isEmpty {
            Color.clear.frame(width: size, height: size)
        } else {
            let scale = size / RInkMetrics.grid
            let margin = RInkMetrics.margin * scale
            let side = size + margin * 2
            // a track that carries its own weight (the tabs) only takes Bold Text's extra
            let grow = weighted
                ? (legibilityWeight == .bold ? RInkMetrics.boldExtra / scale / 2 : 0)
                : (strokeUnits(selected: weight == .selected) - RInkMetrics.drawnStroke) / 2
            Rectangle()
                .frame(width: side, height: side)
                .colorEffect(ShaderLibrary.rInk(
                    .float2(margin, margin),
                    .float2(size, size),
                    .float(RInkMetrics.grid / (size * displayScale)),
                    .color(tint),
                    .float(step.morph),
                    .float(step.neck),
                    .float(grow),
                    .floatArray(step.prims),
                    .floatArray(step.edges.isEmpty ? RInkMetrics.noEdges : step.edges)
                ))
                .frame(width: size, height: size)
        }
    }
}

/// The 24 grid the icons are drawn on (literal-ok: the icon set's own geometry, not layout).
enum RInkMetrics {
    static let grid: CGFloat = 24
    /// The stroke the outlines and tracks were exported at, in grid units.
    static let drawnStroke: CGFloat = 1.75
    /// Room around the frame for a motion that reaches past it, in grid units.
    static let margin: CGFloat = 3
    /// The play triangle's height on the grid (the paywall tile sizes it to its old SF triangle).
    static let playHeight: CGFloat = 15
    /// The privacy hero's lock is 30, the large icon size and a quarter.
    static let lockScale: CGFloat = 1.25
    /// Bold Text's extra stroke, in points.
    static let boldExtra: CGFloat = 0.25
    /// An inline glyph's centre sits this share of its frame above the text's baseline: on the middle of
    /// the capitals, where an icon reads as part of the line.
    static let inlineLift: CGFloat = 0.3
    /// The more dots' diameter on the grid (the transport sizes the glyph so a dot is its 4 pt).
    static let moreDot: CGFloat = 3.2
    /// A polygon-free step still needs one edge for the shader's buffer.
    static let noEdges: [Float] = [0, 0, 0, 0]
    /// One empty primitive, for compiling the shader ahead of use.
    static let noPrims: [Float] = Array(repeating: 0, count: 12)
}

// MARK: - the player

/// One icon's motion. The display link ticks it while it moves; SwiftUI redraws only the icon that reads it.
@MainActor
@Observable
final class RInkPlayer {
    struct Frame {
        let track: RInkTrack
        let progress: Double
    }

    struct Fade {
        let from: String?
        let to: String?
        let amount: Double
        let selected: Bool
    }

    struct FilmFrame {
        let film: RInkFilm
        let progress: Double
        let selected: Bool
    }

    /// The track and progress to draw now, while a track plays.
    private(set) var frame: Frame?
    /// The film and progress to draw now, while a film (RInkFilms) plays.
    private(set) var film: FilmFrame?
    /// A cross-fade between two stills, while one plays (Reduce Motion, or no track for the change).
    private(set) var fade: Fade?
    /// The glyph at rest. It moves to a new glyph only when the motion into it ends.
    private(set) var rest: String?
    private(set) var restSelected: Bool?
    private(set) var arrived = false

    @ObservationIgnored private var run: Run?
    @ObservationIgnored private var ambientOn = false
    @ObservationIgnored private var ambientGlyph: String?

    private enum Curve {
        /// The design system's spring, evaluated by hand (snappy: toggles, pairs).
        case sprung(Spring)
        /// Straight over a length: a baked track keeps its own timing.
        case straight(Double)
        /// The standard curve over a length (the deselect's stroke easing back).
        case eased(Double)
        /// Round and round (the listening mic).
        case loop(Double)
    }

    private struct Run {
        enum Shape {
            case track(RInkTrack, from: Double, to: Double)
            case film(RInkFilm, from: Double, to: Double)
            case fade(from: String?, to: String?, selected: Bool)
        }

        let shape: Shape
        let curve: Curve
        let start: CFTimeInterval
        /// The glyph and selection at rest when it ends.
        let rest: String?
        let selected: Bool?

        var loops: Bool {
            if case .loop = curve {
                return true
            }
            return false
        }
    }

    func appear(glyph: String, selected: Bool) {
        RInkStore.prewarm()
        RInkFilms.prewarm()
        if rest == nil {
            rest = glyph
        }
        if restSelected == nil {
            restSelected = selected
        }
    }

    func change(from old: String, to new: String, reduceMotion: Bool) {
        let selected = restSelected ?? false
        // turning round mid-motion: the same pair, from where the ink is
        if case let .track(track, _, _)? = run?.shape, track.kind == .pair, let at = frame?.progress,
           let pair = RInkStore.pair(from: old, to: new), pair.track.name == track.name, !reduceMotion {
            begin(.track(track, from: at, to: pair.forward ? 1 : 0), curve: .sprung(Self.toggle), rest: new, selected: selected)
            return
        }
        let from = run?.rest ?? rest ?? old
        // a filmed pair (play to pause...): a tap mid-motion turns round, the other film from the mirrored point
        if !reduceMotion, let film = RInkFilms.pair(from: from, to: new) {
            var start = 0.0
            if case let .film(current, _, _)? = run?.shape, current.kind == .pair, current.from == new, let at = self.film?.progress {
                start = 1 - at
            }
            begin(.film(film, from: start, to: 1), curve: .straight(film.ms / 1000 * (1 - start)), rest: new, selected: selected)
            return
        }
        // a new drawing never plays an old track: the old tracks end on the old drawings
        if RInkFilms.covers(from) || RInkFilms.covers(new) {
            begin(.fade(from: from, to: new, selected: selected), curve: .eased(RNumber.motionDurationFast), rest: new, selected: selected)
            return
        }
        if !reduceMotion, let pair = RInkStore.pair(from: from, to: new) {
            begin(.track(pair.track, from: pair.forward ? 0 : 1, to: pair.forward ? 1 : 0), curve: .sprung(Self.toggle), rest: new, selected: selected)
        } else {
            begin(.fade(from: from, to: new, selected: selected), curve: .eased(RNumber.motionDurationFast), rest: new, selected: selected)
        }
    }

    /// F547: podcasts, goals and you "animate a little too much … a little slower" (until calmer films).
    static let calmSelect: Set<String> = ["podcasts", "goals", "you"]
    static let calmSlowdown = 1.35 // literal-ok: F547 tab select slowdown, until new films
    private static func selectLength(_ glyph: String, ms: Double) -> Double {
        ms / 1000 * (calmSelect.contains(glyph) ? calmSlowdown : 1)
    }

    func select(_ glyph: String, selected: Bool, reduceMotion: Bool, replay: Bool = false) {
        guard replay || selected != (run?.selected ?? restSelected ?? false) else { return }
        if RInkFilms.covers(glyph) {
            if selected, !reduceMotion, let film = RInkFilms.motion(glyph, .select) {
                begin(.film(film, from: 0, to: 1), curve: .straight(Self.selectLength(glyph, ms: film.ms)), rest: glyph, selected: true)
            } else {
                // deselect: the stroke eases back and nothing else moves
                begin(.fade(from: glyph, to: glyph, selected: selected), curve: .eased(0), rest: glyph, selected: selected)
            }
            return
        }
        let track = selected ? RInkStore.motion(glyph, .select) : RInkStore.deselect(glyph)
        guard let track, !reduceMotion else {
            begin(.fade(from: glyph, to: glyph, selected: selected), curve: .eased(0), rest: glyph, selected: selected)
            return
        }
        // a tab tapped again mid-motion turns round from where the stroke is
        let from = selected ? 0 : (frame.map { $0.track.kind == .select ? 1 - $0.progress : 0 } ?? 0)
        let curve: Curve = selected ? .straight(Self.selectLength(glyph, ms: track.ms)) : .eased(track.ms / 1000)
        begin(.track(track, from: from, to: 1), curve: curve, rest: glyph, selected: selected)
    }

    func act(_ glyph: String, reduceMotion: Bool) {
        if RInkFilms.covers(glyph) {
            guard !reduceMotion, let film = RInkFilms.motion(glyph, .act) else { return }
            // once per tap: a tap mid-motion restarts the act; any other motion (a pair, a fade) keeps going
            if let run {
                guard case let .film(current, _, _) = run.shape, current.name == film.name else { return }
            }
            begin(.film(film, from: 0, to: 1), curve: .straight(film.ms / 1000), rest: glyph, selected: restSelected)
            return
        }
        guard !reduceMotion, let track = RInkStore.motion(glyph, .act) else { return }
        // once per tap: a tap mid-turn restarts the act; any other motion (a pair, a fade) keeps going
        if let run {
            guard case let .track(current, _, _) = run.shape, current.name == track.name else { return }
        }
        begin(.track(track, from: 0, to: 1), curve: .straight(track.ms / 1000), rest: glyph, selected: restSelected)
    }

    func arrive(_ glyph: String, reduceMotion: Bool) {
        guard !arrived else { return }
        arrived = true
        if !reduceMotion, let film = RInkFilms.motion(glyph, .arrive) {
            begin(.film(film, from: 0, to: 1), curve: .straight(film.ms / 1000), rest: glyph, selected: restSelected)
        } else if !reduceMotion, !RInkFilms.covers(glyph), let track = RInkStore.motion(glyph, .arrive) {
            begin(.track(track, from: 0, to: 1), curve: .straight(track.ms / 1000), rest: glyph, selected: restSelected)
        } else {
            begin(.fade(from: nil, to: glyph, selected: restSelected ?? false), curve: .eased(RNumber.motionDurationFast), rest: glyph, selected: restSelected)
        }
    }

    func ambient(
        _ glyph: String, on: Bool, reduceMotion: Bool,
        lowPower: Bool = ProcessInfo.processInfo.isLowPowerModeEnabled
    ) {
        ambientGlyph = on ? glyph : nil
        settings(reduceMotion: reduceMotion, lowPower: lowPower)
    }

    /// Policy changes apply to the running frame, not only the next interaction.
    func settings(reduceMotion: Bool, lowPower: Bool) {
        ambientOn = ambientGlyph != nil && !reduceMotion && !lowPower
        if let run, reduceMotion || (lowPower && run.loops) {
            begin(
                .fade(from: rest, to: run.rest, selected: run.selected ?? restSelected ?? false),
                curve: .eased(RNumber.motionDurationFast), rest: run.rest, selected: run.selected
            )
        } else {
            resumeAmbient()
        }
    }

    private func resumeAmbient() {
        guard ambientOn, run == nil, let glyph = ambientGlyph, glyph == rest else { return }
        if let film = RInkFilms.motion(glyph, .ambient) {
            begin(.film(film, from: 0, to: 1), curve: .loop(film.ms / 1000), rest: glyph, selected: restSelected)
            return
        }
        guard !RInkFilms.covers(glyph), let track = RInkStore.motion(glyph, .ambient) else { return }
        begin(.track(track, from: 0, to: 1), curve: .loop(track.ms / 1000), rest: glyph, selected: restSelected)
    }

    /// Off screen: settle at once, and discard any ambient request waiting behind a foreground motion.
    func stop() {
        ambientOn = false
        ambientGlyph = nil
        guard let run else { return }
        finish(run, resuming: false)
    }

    private func begin(_ shape: Run.Shape, curve: Curve, rest: String?, selected: Bool?) {
        let run = Run(shape: shape, curve: curve, start: CACurrentMediaTime(), rest: rest, selected: selected)
        self.run = run
        // the first frame is drawn in this same update, at the start of the motion
        apply(run, value: 0)
        RInkClock.shared.add(self)
    }

    /// The progress at every 120 fps frame of a track played on its own curve, for the film strips.
    nonisolated static func filmProgress(_ track: RInkTrack) -> [Double] {
        let frame = 1.0 / 120
        var out: [Double] = []
        var time = 0.0
        if track.kind == .pair {
            let spring = Spring(response: RNumber.motionSpringSnappyResponse, dampingRatio: RNumber.motionSpringSnappyDamping)
            while time <= spring.settlingDuration {
                out.append(min(max(spring.value(target: 1.0, time: time), 0), 1))
                time += frame
            }
        } else {
            let length = track.ms / 1000
            while time <= length + frame / 2 {
                let unit = min(time / length, 1)
                out.append(track.kind == .drive ? standard.value(at: unit) : unit)
                time += frame
            }
        }
        return out
    }

    /// One display frame. Returns false when the motion has ended.
    func tick(_ now: CFTimeInterval) -> Bool {
        guard let run else { return false }
        let time = max(0, now - run.start)
        let value: Double
        var done = false
        switch run.curve {
        case let .sprung(spring):
            value = spring.value(target: 1.0, time: time)
            done = time >= spring.settlingDuration || (time > 0.05 && abs(1 - value) < 0.002)
        case let .straight(length):
            value = length > 0 ? min(time / length, 1) : 1
            done = value >= 1
        case let .eased(length):
            let unit = length > 0 ? min(time / length, 1) : 1
            value = Self.standard.value(at: unit)
            done = unit >= 1
        case let .loop(length):
            let laps = length > 0 ? time / length : 1
            value = laps.truncatingRemainder(dividingBy: 1)
            // the mic stops at the end of a breath, never halfway
            done = !ambientOn && laps >= 1 && value < Self.loopStop
        }
        if done {
            finish(run)
            return self.run != nil
        }
        apply(run, value: value)
        return true
    }

    private func apply(_ run: Run, value: Double) {
        switch run.shape {
        case let .track(track, from, to):
            frame = Frame(track: track, progress: min(max(from + (to - from) * value, 0), 1))
            fade = nil
            film = nil
        case let .film(clip, from, to):
            film = FilmFrame(film: clip, progress: min(max(from + (to - from) * value, 0), 1), selected: run.selected ?? restSelected ?? false)
            frame = nil
            fade = nil
        case let .fade(from, to, selected):
            fade = Fade(from: from, to: to, amount: min(max(value, 0), 1), selected: selected)
            frame = nil
            film = nil
        }
    }

    private func finish(_ run: Run, resuming: Bool = true) {
        self.run = nil
        frame = nil
        fade = nil
        film = nil
        if let next = run.rest {
            rest = next
        }
        if let selected = run.selected {
            restSelected = selected
        }
        if resuming {
            resumeAmbient()
        }
    }

    private static let toggle = Spring(response: RNumber.motionSpringSnappyResponse, dampingRatio: RNumber.motionSpringSnappyDamping)
    // motion.curve.standard (RMotion.standard), evaluated by hand.
    // literal-ok: motion.curve.standard
    nonisolated static let standard = UnitCurve.bezier(startControlPoint: UnitPoint(x: 0.16, y: 1), endControlPoint: UnitPoint(x: 0.3, y: 1))
    /// A loop ends within its first frames after the switch goes off.
    private static let loopStop = 0.05
}

// MARK: - the clock

/// The display's own clock, running only while an icon moves (SPIKE.md: the one driver that steps at 120 Hz).
@MainActor
final class RInkClock: NSObject {
    static let shared = RInkClock()

    private var link: CADisplayLink?
    private var players: [ObjectIdentifier: RInkPlayer] = [:]

    func add(_ player: RInkPlayer) {
        players[ObjectIdentifier(player)] = player
        guard link == nil else { return }
        let link = CADisplayLink(target: self, selector: #selector(tick(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120) // literal-ok: ProMotion range
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    @objc private func tick(_ link: CADisplayLink) {
        // the time this frame will be on glass
        let now = link.targetTimestamp
        for (key, player) in players where !player.tick(now) {
            players[key] = nil
        }
        if players.isEmpty {
            link.invalidate()
            self.link = nil
        }
    }
}
