import CoreGraphics
import Foundation
@testable import Retrospect
import Testing

/// F576: the journal's heat row. The mapping from a voice level to a cell's colour band, size and place is pure.
@Suite(.timeLimit(.minutes(1)))
struct RVoiceHeatTests {
    @Test("the palette is the listening glow's ramp, coolest first: blue to amber, seven bands")
    func paletteIsTheHeatMap() {
        let palette = RVoiceHeatPalette.heatMap
        #expect(palette.bands == RListeningGlowStyle.light.stops.map(\.hex))
        // the glow's two picks share one ramp; if they ever part, the row has to choose
        #expect(RListeningGlowStyle.light.stops == RListeningGlowStyle.dark.stops)
        #expect(RVoiceHeat.curve == RListeningGlowStyle.dark.heatCurve)
        #expect(palette.bands.count == 7)
        #expect(palette.bands.first == "1C6FA6")
        #expect(palette.bands.last == "E7A51E")
    }

    @Test("the room is no band; a voice picks a band that only warms as it gets louder, and the loudest is the last")
    func levelPicksBand() {
        #expect(RVoiceHeat.band(level: 0, bands: 7) == nil)
        #expect(RVoiceHeat.band(level: RVoiceHeat.floor / 2, bands: 7) == nil)
        #expect(RVoiceHeat.band(level: RVoiceHeat.floor, bands: 7) == 0)
        #expect(RVoiceHeat.band(level: 1, bands: 7) == 6)
        var last = 0
        for step in 1 ... 100 {
            let band = RVoiceHeat.band(level: Double(step) / 100, bands: 7) ?? 0
            #expect(band >= last)
            #expect(band < 7)
            last = band
        }
        // out of range is clamped, never a crash or a band past the end
        #expect(RVoiceHeat.band(level: 4, bands: 7) == 6)
        #expect(RVoiceHeat.band(level: -1, bands: 7) == nil)
        #expect(RVoiceHeat.band(level: 0.5, bands: 0) == nil)
    }

    @Test("ordinary speech reaches the warm half of the ramp")
    func speechIsWarm() {
        #expect((RVoiceHeat.band(level: 0.5, bands: 7) ?? 0) >= 3)
    }

    @Test("a quiet cell is the small dot; a voice is always bigger, and the loudest is the whole square")
    func levelPicksSize() {
        #expect(RVoiceHeat.scale(level: 0) == RVoiceHeat.restScale)
        #expect(RVoiceHeat.scale(level: RVoiceHeat.floor) == RVoiceHeat.voiceScale)
        #expect(RVoiceHeat.scale(level: 1) == 1)
        #expect(RVoiceHeat.scale(level: 0.3) > RVoiceHeat.voiceScale)
        #expect(RVoiceHeat.scale(level: 0.3) < RVoiceHeat.scale(level: 0.8))
    }

    @Test("the track keeps one cell for each step of time, each holding its loudest moment")
    func trackKeepsPeaks() {
        var track = RVoiceHeatTrack()
        track.advance(level: 0.2, by: RVoiceHeatTrack.step * 0.4)
        track.advance(level: 0.9, by: RVoiceHeatTrack.step * 0.4)
        #expect(track.cells.isEmpty)
        #expect(track.live == 0.9)
        // the step runs out: the cell is kept with its peak, and the next starts from the level now
        track.advance(level: 0.1, by: RVoiceHeatTrack.step * 0.4)
        #expect(track.cells == [0.9])
        #expect(track.live == 0.1)
        // the still meter reads the last whole cell, so it steps with the cells and never flickers between them
        #expect(track.settled == 0.9)
        #expect(RVoiceHeatTrack().settled == 0)
        #expect(track.phase > 0)
        #expect(track.phase < 1)
    }

    @Test("a long frame fills whole cells and never loses the phase; the track never grows past its capacity")
    func trackIsBounded() {
        var track = RVoiceHeatTrack()
        track.advance(level: 0.5, by: RVoiceHeatTrack.step * 3.5)
        #expect(track.cells.count == 3)
        #expect(abs(track.phase - 0.5) < 0.0001)
        for _ in 0 ..< 500 {
            track.advance(level: 1, by: RVoiceHeatTrack.step)
        }
        #expect(track.cells.count == RVoiceHeatTrack.capacity)
        // a negative interval (a clock stepping back) moves nothing
        let before = track
        track.advance(level: 0, by: -1)
        #expect(track.cells == before.cells)
        #expect(track.phase == before.phase)
    }

    @Test("the row: the newest cell is born at the trailing edge, cells sit one pitch apart, and none is drawn past the leading edge")
    func slotsTravel() {
        var track = RVoiceHeatTrack()
        for level in [0.2, 0.4, 0.6, 0.8] {
            track.advance(level: level, by: RVoiceHeatTrack.step)
        }
        let slots = RVoiceHeat.slots(track: track, width: 120, cell: 8, gap: 4)
        #expect(slots.count == 5)
        // the cell being filled: at the trailing edge, not yet there
        #expect(slots[0].x == 116)
        #expect(slots[0].presence == 0)
        // then the kept ones, newest first, one pitch apart
        #expect(slots.dropFirst().map(\.level) == [0.8, 0.6, 0.4, 0.2])
        #expect(slots[1].x == 104)
        #expect(slots[2].x == 92)
        #expect(slots[1].presence == 1)
        // half a step later everything has moved half a pitch toward the leading edge
        track.advance(level: 0.8, by: RVoiceHeatTrack.step / 2)
        let later = RVoiceHeat.slots(track: track, width: 120, cell: 8, gap: 4)
        #expect(abs(later[1].x - 98) < 0.001)
        #expect(later[0].presence > 0)
        #expect(later[0].presence < 1)
    }

    @Test("cells dissolve over the last three pitches and a full track never draws outside the row")
    func slotsFadeAtTheLeadingEdge() {
        var track = RVoiceHeatTrack()
        for _ in 0 ..< RVoiceHeatTrack.capacity {
            track.advance(level: 1, by: RVoiceHeatTrack.step)
        }
        let slots = RVoiceHeat.slots(track: track, width: 120, cell: 8, gap: 4)
        #expect(slots.count < RVoiceHeatTrack.capacity)
        // the widest box (a 13-inch iPad) still ends in the fade, never at the oldest kept cell
        #expect(RVoiceHeat.slots(track: track, width: 1032, cell: 8, gap: 4).count < RVoiceHeatTrack.capacity)
        #expect(slots.allSatisfy { $0.x > -4 && $0.x <= 116 })
        #expect(slots.allSatisfy { $0.presence >= 0 && $0.presence <= 1 })
        let leading = slots.filter { $0.x < 36 }
        #expect(!leading.isEmpty)
        #expect(leading.allSatisfy { $0.presence < 1 })
        #expect(RVoiceHeat.slots(track: track, width: 0, cell: 8, gap: 4).isEmpty)
    }

    @Test("Reduce Motion: a still meter. The cells stand where they are and light from the leading edge with the level")
    func stillMeter() {
        #expect(RVoiceHeat.lit(level: 0, count: 10) == 0)
        #expect(RVoiceHeat.lit(level: 1, count: 10) == 10)
        #expect(RVoiceHeat.lit(level: 0.5, count: 10) > RVoiceHeat.lit(level: 0.2, count: 10))
        #expect(RVoiceHeat.lit(level: 0.5, count: 0) == 0)
        let quiet = RVoiceHeat.meter(level: 0, width: 116, cell: 8, gap: 4)
        let loud = RVoiceHeat.meter(level: 1, width: 116, cell: 8, gap: 4)
        #expect(quiet.count == 10)
        // the same places whatever the level: nothing travels
        #expect(quiet.map(\.x) == loud.map(\.x))
        #expect(quiet.map(\.x).first == 4)
        #expect(quiet.allSatisfy { $0.level == 0 && $0.presence == 1 })
        // lit cells warm along the row: the last is the hottest band
        #expect(loud.allSatisfy { $0.level >= RVoiceHeat.floor })
        #expect(RVoiceHeat.band(level: loud[0].level, bands: 7) == 0)
        #expect(RVoiceHeat.band(level: loud[9].level, bands: 7) == 6)
        #expect(RVoiceHeat.meter(level: 1, width: 4, cell: 8, gap: 4).isEmpty)
    }

    @MainActor
    @Test("the meter steps the track from the timeline's dates, and a stale date never floods the row")
    func meterFollowsTheClock() {
        let meter = RVoiceHeatMeter()
        let start = Date(timeIntervalSinceReferenceDate: 1000)
        #expect(meter.frame(level: 0.5, at: start).cells.isEmpty)
        let track = meter.frame(level: 0.5, at: start.addingTimeInterval(RVoiceHeatTrack.step * 1.5))
        #expect(track.cells.count == 1)
        // the app was away for a minute: one cell's worth, not six hundred
        let away = meter.frame(level: nil, at: start.addingTimeInterval(60))
        #expect(away.cells.count <= 3)
        // Reduce Motion's meter steps with the cells, so it is drawn once a cell, not 120 times a second
        #expect(RVoiceHeatRow.interval(still: true) == RVoiceHeatTrack.step)
        #expect(RVoiceHeatRow.interval(still: false) == RVoiceHeatRow.frameInterval)
    }
}
