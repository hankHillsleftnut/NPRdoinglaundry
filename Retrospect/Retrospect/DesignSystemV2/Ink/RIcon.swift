//
//  RIcon.swift
//  Every icon in the app as liquid ink (F133, F148, PLAN.md §3). At rest an icon is a plain vector path:
//  no shader, no clock, no cost, the same as a row of SF Symbols. While it changes it is drawn by the ink
//  shader (RInk.metal), one step of its baked track per display frame, driven by the display link: the
//  only driver measured to step at a true 120 Hz on the phone with 60 icons at once and no hitch (SPIKE.md,
//  F202). When the motion ends the path takes over again, at the same shape. The player and the clock are in
//  RInkPlayer.swift; the new drawings and their films in RInkFilms.swift.
//
//  What moves when (PLAN.md §2):
//  - `glyph` changes: the pair's track if there is one (play to pause, mic to send...), otherwise a 140 ms
//    cross-fade. A change mid-motion turns round from where the ink is.
//  - `act` changes: the control was used, the icon plays its act once.
//  - `weight` becomes `.selected`: a tab comes alive (F166) over one tempo (motion.duration.tabSelect) and its
//    stroke grows to the selected weight; leaving it, the stroke eases back over motion.duration.fast and a select
//    cut short fades into the still from where it was. With `selectsOnContact` (the tab bar, F631) the select
//    motion belongs to a finger on the icon (`selectionAct`): a weight that changes on its own only eases the stroke.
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
    /// The select motion plays only for a contact (`selectionAct`); a weight change with no finger on the icon (a
    /// swipe between pages, a programmatic change) eases the stroke and plays nothing (F631).
    var selectsOnContact = false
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
        selectsOnContact: Bool = false,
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
        self.selectsOnContact = selectsOnContact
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
                player.select(glyph.rawValue, selected: new == .selected, reduceMotion: reduceMotion, quiet: selectsOnContact)
            }
            .onChange(of: selectionAct) { _, contact in
                guard contact != nil else { return }
                player.select(glyph.rawValue, selected: weight == .selected, reduceMotion: reduceMotion, replay: true)
            }
            .onChange(of: act) {
                player.act(glyph.rawValue, reduceMotion: reduceMotion)
            }
            .onChange(of: arrives) { _, now in
                if now {
                    player.arrive(glyph.rawValue, reduceMotion: reduceMotion)
                }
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
            filmDrawing(film.film.drawing(at: film.progress), weight: film.weight)
        } else if let filmFrame {
            ink(filmFrame.track.step(at: filmFrame.progress), weighted: filmFrame.track.weighted)
        } else if let progress, progress > 0.0005, !RInkFilms.covers(glyph.rawValue), let track = RInkStore.motion(glyph.rawValue, .drive) {
            ink(track.step(at: progress), weighted: track.weighted)
        } else if let frame = player.frame {
            ink(frame.track.step(at: frame.progress), weighted: frame.track.weighted)
        } else if let fade = player.fade {
            if fade.held == nil, fade.from == fade.to {
                // the same drawing: only the stroke settles
                still(fade.to, weight: fade.weight)
            } else {
                ZStack {
                    if let held = fade.held {
                        filmDrawing(held, weight: fade.weight).opacity(1 - fade.amount)
                    } else {
                        still(fade.from, weight: fade.weight).opacity(1 - fade.amount)
                    }
                    still(fade.to, weight: fade.weight).opacity(fade.amount)
                }
            }
        } else if arrives, !player.arrived, !reduceMotion, let opening = RInkFilms.opening(glyph.rawValue, .arrive) {
            // the first frame before the arrival starts: the film's first frame, never the finished still
            filmDrawing(opening, weight: 0)
        } else if arrives, !player.arrived, !reduceMotion, !RInkFilms.covers(glyph.rawValue), let track = RInkStore.motion(glyph.rawValue, .arrive) {
            // the first frame before the arrival starts: its first step, never the finished still
            ink(track.step(at: 0), weighted: false)
        } else if arrives, !player.arrived {
            // no motion to play (no arrival, or Reduce Motion): arrive() fades in from nothing, so this is nothing too
            Color.clear.frame(width: size, height: size)
        } else {
            still(player.rest ?? glyph.rawValue, weight: (player.restSelected ?? (weight == .selected)) ? 1 : 0)
        }
    }

    // MARK: drawing

    private func strokeUnits(selected: Bool) -> CGFloat {
        let resting = selected ? .selected : (weight == .selected ? .regular : weight)
        let points = resting.points(at: size, boldText: legibilityWeight == .bold)
        return max(RInkMetrics.drawnStroke, points * RInkMetrics.grid / size)
    }

    /// The stroke at a weight between regular (0) and selected (1), so a tab's stroke can grow and settle.
    private func strokeUnits(weight amount: Double) -> CGFloat {
        let regular = strokeUnits(selected: false)
        return regular + (strokeUnits(selected: true) - regular) * CGFloat(min(max(amount, 0), 1))
    }

    /// The still outline, thickened to the stroke this size and weight want (the outline is drawn at 1.75 of
    /// the 24 grid; a stroke of the difference round its edge is exactly the shader's `grow`).
    @ViewBuilder private func still(_ icon: String?, weight amount: Double) -> some View {
        if let icon, let frame = RInkFilms.still(icon) {
            filmDrawing(frame, weight: amount)
        } else if let icon, let path = RInkStore.still(icon) {
            let scale = size / RInkMetrics.grid
            let outline = path.applying(CGAffineTransform(scaleX: scale, y: scale))
            let edge = (strokeUnits(weight: amount) - RInkMetrics.drawnStroke) * scale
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
    private func filmDrawing(_ frame: RInkFilmFrame, weight amount: Double) -> some View {
        let stroke = strokeUnits(weight: amount)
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
