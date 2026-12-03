//
//  RVoiceHeat.swift
//  F576 (founder, 3 Dec): the journal's message box listens, "with all of the colors from the heat maps".
//  The heat map is the listening glow's thermal ramp (F190–F257: blue when soft, through mauve and coral to
//  amber when loud). Here it is drawn small and calm, inside the box: a row of little squares, one for each
//  tenth of a second of your voice, newest at the trailing edge. A quiet moment is a small grey dot; a voice
//  is a square, bigger and warmer the louder it is. The row travels toward the leading edge and fades there.
//
//  The mapping (level → band, size, place) is pure and tested (RVoiceHeatTests). The view is one
//  `TimelineView` over one `Canvas`, asked for 120 frames a second; it reads the level once a frame from a
//  closure, so the composer around it never re-evaluates for a frame. Reduce Motion draws a still meter
//  instead: nothing travels, the squares light from the leading edge as far as the level reaches, in steps.
//
import SwiftUI

// MARK: The palette

/// The colours a voice level is drawn in, coolest first. The one input: swap it and every heat cell follows.
struct RVoiceHeatPalette: Equatable {
    /// Hex, coolest first; a level picks one band, never a blend (F210: spotty, not smooth).
    var bands: [String]

    /// The heat map: the listening glow's ramp, his Glow Lab pick (F257), unchanged.
    static let heatMap = RVoiceHeatPalette(bands: RListeningGlowStyle.light.stops.map(\.hex))

    @MainActor var colors: [Color] {
        bands.map { RListeningGlowSprite.color($0) }
    }
}

// MARK: The mapping (pure)

enum RVoiceHeat {
    /// Under this the mic hears the room, not a voice: the cell stays a cool grey dot.
    static let floor = 0.06 // literal-ok: the ear's level at rest in a quiet room sits under this
    /// Bends the level before it picks a band, so ordinary speech reaches the warm bands (the glow's dark curve, F257).
    static let curve = RListeningGlowStyle.dark.heatCurve
    /// A quiet cell's size, as a share of a full square.
    static let restScale = 0.5 // literal-ok: a dot half the square, as the goal calendar's cool day reads
    /// The softest voice's size; the loudest is the whole square.
    static let voiceScale = 0.75 // literal-ok: a voice is always clearly bigger than the resting dot
    /// A square's corner, as a share of its side.
    static let cornerRatio = 0.28 // literal-ok: the goal calendar's day square (2.25 on 8)
    /// How many cells at the leading edge fade out.
    static let fadeCells = 3.0 // literal-ok: the last three cells dissolve; a hard edge would clip them

    /// The level as heat, 0…1: nothing under the floor, then bent by the curve.
    static func heat(_ level: Double) -> Double {
        let level = min(max(level, 0), 1)
        guard level >= floor else { return 0 }
        return pow((level - floor) / (1 - floor), curve)
    }

    /// The band a level is drawn in (0 is the coolest); nil while it is only the room.
    static func band(level: Double, bands: Int) -> Int? {
        guard bands > 0, min(max(level, 0), 1) >= floor else { return nil }
        return min(Int(heat(level) * Double(bands)), bands - 1)
    }

    /// A cell's size as a share of the square: the resting dot, or a voice growing with its heat.
    static func scale(level: Double) -> Double {
        guard min(max(level, 0), 1) >= floor else { return restScale }
        return voiceScale + (1 - voiceScale) * heat(level)
    }

    /// One cell as it is drawn: where its centre is, the level it holds, and how present it is (0…1).
    struct Slot: Equatable {
        var x: CGFloat
        var level: Double
        var presence: Double
    }

    /// The travelling row: the cell being filled is born at the trailing edge, and every cell moves one pitch
    /// toward the leading edge for each step of time. Newest first; cells past the leading edge are left out.
    static func slots(track: RVoiceHeatTrack, width: CGFloat, cell: CGFloat, gap: CGFloat) -> [Slot] {
        let pitch = cell + gap
        guard width > 0, pitch > 0 else { return [] }
        let fade = Double(pitch) * fadeCells
        var slots: [Slot] = []
        // the live cell first, then the kept ones, newest to oldest
        let levels = [track.live] + track.cells.reversed()
        for (index, level) in levels.enumerated() {
            let x = width - cell / 2 - (CGFloat(index) + CGFloat(track.phase)) * pitch
            guard x > -cell / 2 else { break }
            let born = index == 0 ? smooth(track.phase) : 1
            let leaving = min(max(Double(x) / fade, 0), 1)
            slots.append(Slot(x: x, level: level, presence: born * leaving))
        }
        return slots
    }

    /// How many of `count` cells a level lights (the still meter).
    static func lit(level: Double, count: Int) -> Int {
        guard count > 0 else { return 0 }
        return min(Int((heat(level) * Double(count)).rounded()), count)
    }

    /// Reduce Motion's row: nothing travels. The cells stand still and light from the leading edge as far as
    /// the level reaches, each in the colour of its own place on the ramp.
    static func meter(level: Double, width: CGFloat, cell: CGFloat, gap: CGFloat) -> [Slot] {
        let pitch = cell + gap
        guard width >= cell, pitch > 0 else { return [] }
        let count = Int((width + gap) / pitch)
        let reach = lit(level: level, count: count)
        return (0 ..< count).map { index in
            let place = Double(index + 1) / Double(count)
            return Slot(x: cell / 2 + CGFloat(index) * pitch, level: index < reach ? max(place, floor) : 0, presence: 1)
        }
    }

    /// Smoothstep: a cell arrives without a start or a stop.
    static func smooth(_ value: Double) -> Double {
        let t = min(max(value, 0), 1)
        return t * t * (3 - 2 * t) // literal-ok: smoothstep
    }
}

// MARK: The row's memory

/// What the row remembers: one level for each step of time, newest last, and the cell being filled now.
struct RVoiceHeatTrack: Equatable {
    /// Seconds one cell holds.
    static let step = 0.1 // literal-ok: ten cells a second, so the row travels at walking pace (120 pt/s)
    /// The most cells kept: more than the widest box can show, so the oldest always leaves through the fade.
    static let capacity = 160 // literal-ok: 1,920 pt of row at the default size; a 13-inch iPad is 1,032 wide

    private(set) var cells: [Double] = []
    /// The loudest level heard so far in the cell being filled.
    private(set) var live = 0.0
    /// How far through the cell being filled, 0..<1.
    private(set) var phase = 0.0

    /// The level the still meter shows: the last whole cell's, so it steps ten times a second and never flickers.
    var settled: Double {
        cells.last ?? live
    }

    /// Moves time on by `interval` seconds with the mic at `level`. A cell holds its loudest moment.
    mutating func advance(level: Double, by interval: Double) {
        let level = min(max(level, 0), 1)
        live = max(live, level)
        phase += max(interval, 0) / Self.step
        while phase >= 1 {
            cells.append(live)
            if cells.count > Self.capacity {
                cells.removeFirst(cells.count - Self.capacity)
            }
            live = level
            phase -= 1
        }
    }
}

/// Steps the track once a frame from the timeline's date. A reference, so a frame never invalidates a view.
@MainActor
final class RVoiceHeatMeter {
    /// A frame further apart than this (the app was away) counts as this much.
    static let longestFrame = 0.1 // literal-ok: one cell; a stale date never floods the row

    private(set) var track = RVoiceHeatTrack()
    private var last: Date?

    func frame(level: Double?, at now: Date) -> RVoiceHeatTrack {
        let interval = min(max(now.timeIntervalSince(last ?? now), 0), Self.longestFrame)
        last = now
        track.advance(level: level ?? 0, by: interval)
        return track
    }
}

// MARK: The view

/// The heat row: your voice's last few seconds as small squares in the heat map's colours.
struct RVoiceHeatRow: View {
    /// The live level, 0…1, read once a frame. Without a source the timeline is paused and nothing is drawn.
    let level: (() -> Double?)?
    var palette = RVoiceHeatPalette.heatMap

    @State private var meter = RVoiceHeatMeter()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .body) private var cell = RDimension.space2
    @ScaledMetric(relativeTo: .body) private var gap = RDimension.space1

    /// ProMotion's frame: the timeline is asked for 120 a second (Info.plist lifts the phone's 60 cap).
    static let frameInterval = 1.0 / 120 // literal-ok: 120 fps (performance bar, 14 Nov)
    /// The glow each warm square casts, as a share of the square.
    static let bloomRatio = 0.5 // literal-ok: a soft light half a square wide, inside the row's own room
    static let bloomOpacity = 0.45 // literal-ok: the bloom is a hint of the colour, never a second light

    /// The square, and a whole square above and below: the bloom (a blur of half a square) fades out inside it.
    private var rowHeight: CGFloat {
        cell * 3 // literal-ok: the bloom's room, twice its blur each side, so it is never cut off flat
    }

    /// How often the row is drawn: every ProMotion frame while it travels; Reduce Motion's still meter only
    /// changes when a cell completes, so it is drawn once a cell.
    static func interval(still: Bool) -> Double {
        still ? RVoiceHeatTrack.step : frameInterval
    }

    var body: some View {
        let ink = Ink(cell: cell, colors: palette.colors, idle: RColor.voiceWaveIdle)
        let (space, still) = (gap, reduceMotion)
        TimelineView(.animation(minimumInterval: Self.interval(still: still), paused: level == nil)) { context in
            let track = meter.frame(level: level?(), at: context.date)
            Canvas { canvas, size in
                let slots = still
                    ? RVoiceHeat.meter(level: track.settled, width: size.width, cell: ink.cell, gap: space)
                    : RVoiceHeat.slots(track: track, width: size.width, cell: ink.cell, gap: space)
                Self.draw(slots, on: &canvas, height: size.height, ink: ink)
            }
        }
        .frame(height: rowHeight)
        // the row leaves the mic toward the leading edge, whichever side that is
        .flipsForRightToLeftLayoutDirection(true)
        .accessibilityHidden(true)
    }

    /// What a frame is drawn with.
    private struct Ink {
        let cell: CGFloat
        let colors: [Color]
        let idle: Color
    }

    private static func draw(_ slots: [RVoiceHeat.Slot], on canvas: inout GraphicsContext, height: CGFloat, ink: Ink) {
        func path(_ slot: RVoiceHeat.Slot) -> Path {
            let side = ink.cell * RVoiceHeat.scale(level: slot.level)
            let rect = CGRect(x: slot.x - side / 2, y: (height - side) / 2, width: side, height: side)
            return RShape.rect(side * RVoiceHeat.cornerRatio).path(in: rect)
        }
        func color(_ slot: RVoiceHeat.Slot) -> Color? {
            RVoiceHeat.band(level: slot.level, bands: ink.colors.count).map { ink.colors[$0] }
        }
        // the bloom first, under the squares: only a voice casts one
        canvas.drawLayer { layer in
            layer.addFilter(.blur(radius: ink.cell * bloomRatio))
            for slot in slots {
                if let color = color(slot) {
                    layer.fill(path(slot), with: .color(color.opacity(slot.presence * bloomOpacity)))
                }
            }
        }
        for slot in slots {
            canvas.fill(path(slot), with: .color((color(slot) ?? ink.idle).opacity(slot.presence)))
        }
    }
}

#if DEBUG
#Preview("heat row") {
    VStack(alignment: .leading, spacing: RDimension.space6) {
        TimelineView(.animation) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            // a fake voice: two slow sines, 0…1
            let level = max(sin(t * 5) * sin(t * 1.3), 0) // literal-ok: debug-only fake level
            RVoiceHeatRow(level: { level })
        }
        RVoiceHeatRow(level: nil)
    }
    .padding(RDimension.spaceScreenMargin)
    .background(RColor.backgroundRaised)
}
#endif
