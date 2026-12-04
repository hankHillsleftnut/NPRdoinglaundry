//
//  RInkPlayer.swift
//  One ink icon's motion (RIcon draws what it says) and the display clock that steps every moving icon.
//
//  Stroke weight is a number here, 0 regular to 1 selected, so it can move: a tab's stroke grows over its select
//  film and settles back over a short ease when the tab is left, never in one frame.
//
import QuartzCore
import SwiftUI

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
        /// A film cut short (a tab left mid-select): it fades out from where it was, in place of `from`'s still.
        let held: RInkFilmFrame?
        let amount: Double
        /// 0 regular to 1 selected.
        let weight: Double
    }

    struct FilmFrame {
        let film: RInkFilm
        let progress: Double
        /// 0 regular to 1 selected.
        let weight: Double
    }

    /// The track and progress to draw now, while a track plays.
    private(set) var frame: Frame?
    /// The film and progress to draw now, while a film (RInkFilms) plays.
    private(set) var film: FilmFrame?
    /// A cross-fade between two stills, while one plays (Reduce Motion, no track for the change, a weight settling).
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
        /// The standard curve over a length (a stroke settling, a cross-fade).
        case eased(Double)
        /// Round and round (the listening mic).
        case loop(Double)
    }

    private struct Run {
        enum Shape {
            case track(RInkTrack, from: Double, to: Double)
            case film(RInkFilm, from: Double, to: Double)
            case fade(from: String?, to: String?, held: RInkFilmFrame?)
        }

        let shape: Shape
        let curve: Curve
        let start: CFTimeInterval
        /// The glyph and selection at rest when it ends.
        let rest: String?
        let selected: Bool?
        /// The stroke weight from the start of the run to its end (0 regular, 1 selected).
        let weight: (from: Double, to: Double)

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
            begin(.fade(from: from, to: new, held: nil), curve: .eased(RNumber.motionDurationFast), rest: new, selected: selected)
            return
        }
        if !reduceMotion, let pair = RInkStore.pair(from: from, to: new) {
            begin(.track(pair.track, from: pair.forward ? 0 : 1, to: pair.forward ? 1 : 0), curve: .sprung(Self.toggle), rest: new, selected: selected)
        } else {
            begin(.fade(from: from, to: new, held: nil), curve: .eased(RNumber.motionDurationFast), rest: new, selected: selected)
        }
    }

    /// F547: every tab's select plays over one tempo (motion.duration.tabSelect). F631: the select films are filmed
    /// at that length (tools/ink/films/calm-select.mjs), 120 frames a second, so nothing is stretched, and they never
    /// take the icon away. The display clock is not aligned to the film's frames: a tick between two frames blends them.
    static let tabSelectLength = RNumber.motionDurationTabSelect

    /// `quiet` (F631): the selection came with no finger on the icon (a swipe between pages, a deep link), so nothing
    /// plays: the stroke only eases to its new weight.
    func select(_ glyph: String, selected: Bool, reduceMotion: Bool, replay: Bool = false, quiet: Bool = false) {
        guard replay || selected != (run?.selected ?? restSelected ?? false) else { return }
        if RInkFilms.covers(glyph) {
            if selected, !reduceMotion, !quiet, let film = RInkFilms.motion(glyph, .select) {
                // the stroke grows over the film, from the weight it had, and lands on the selected still's
                begin(.film(film, from: 0, to: 1), curve: .straight(Self.tabSelectLength), rest: glyph, selected: true, weight: (weightNow, 1))
            } else {
                settle(glyph, selected: selected)
            }
            return
        }
        let track = selected ? RInkStore.motion(glyph, .select) : RInkStore.deselect(glyph)
        guard let track, !reduceMotion, !(quiet && selected) else {
            settle(glyph, selected: selected)
            return
        }
        // a tab tapped again mid-motion turns round from where the stroke is
        let from = selected ? 0 : (frame.map { $0.track.kind == .select ? 1 - $0.progress : 0 } ?? 0)
        let curve: Curve = selected ? .straight(Self.tabSelectLength) : .eased(track.ms / 1000)
        begin(.track(track, from: from, to: 1), curve: curve, rest: glyph, selected: selected)
    }

    /// The stroke eases to its new weight and nothing else moves; a select film cut short fades into the still from
    /// the frame it had reached, so a quick tab change never snaps.
    private func settle(_ glyph: String, selected: Bool) {
        let held = film.map { $0.film.drawing(at: $0.progress) }
        begin(
            .fade(from: glyph, to: glyph, held: held), curve: .eased(RNumber.motionDurationFast),
            rest: glyph, selected: selected, weight: (weightNow, selected ? 1 : 0)
        )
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
            begin(.fade(from: nil, to: glyph, held: nil), curve: .eased(RNumber.motionDurationFast), rest: glyph, selected: restSelected)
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
            begin(.fade(from: rest, to: run.rest, held: nil), curve: .eased(RNumber.motionDurationFast), rest: run.rest, selected: run.selected)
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

    /// The stroke weight being drawn now (0 regular, 1 selected).
    private var weightNow: Double {
        film?.weight ?? fade?.weight ?? ((restSelected ?? false) ? 1 : 0)
    }

    /// Starts a run. `weight` is the stroke's path over it; by default it holds at the weight the run ends with.
    private func begin(_ shape: Run.Shape, curve: Curve, rest: String?, selected: Bool?, weight: (from: Double, to: Double)? = nil) {
        let resting: Double = (selected ?? restSelected ?? false) ? 1 : 0
        let run = Run(shape: shape, curve: curve, start: CACurrentMediaTime(), rest: rest, selected: selected, weight: weight ?? (resting, resting))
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
        let unit = min(max(value, 0), 1)
        let weight = run.weight.from + (run.weight.to - run.weight.from) * unit
        switch run.shape {
        case let .track(track, from, to):
            frame = Frame(track: track, progress: min(max(from + (to - from) * value, 0), 1))
            fade = nil
            film = nil
        case let .film(clip, from, to):
            film = FilmFrame(film: clip, progress: min(max(from + (to - from) * value, 0), 1), weight: weight)
            frame = nil
            fade = nil
        case let .fade(from, to, held):
            fade = Fade(from: from, to: to, held: held, amount: unit, weight: weight)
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
