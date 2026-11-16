import Foundation
@testable import Retrospect
import SwiftUI
import Testing
import UIKit

/// F257, the listening glow: each turn's meter starts from silence and never runs backwards, both
/// layers get one frame's values, and the engine survives an empty first layout without hoarding halos.
@MainActor
struct RListeningGlowTests {
    private let start = Date(timeIntervalSinceReferenceDate: 1000)

    private func loud(_ meter: RListeningGlowMeter, style: RListeningGlowStyle) -> Date {
        var now = start
        for _ in 0 ..< 120 {
            now += 1.0 / 120
            _ = meter.frame(listening: true, raw: 1, at: now, style: style)
        }
        return now
    }

    @Test("a time earlier than the last frame moves nothing")
    func staleDateIsNoStep() {
        let meter = RListeningGlowMeter()
        let now = loud(meter, style: .light)
        let level = meter.level, clock = meter.clock
        meter.step(raw: 0, at: now - 5, style: .light)
        #expect(meter.level == level)
        #expect(meter.clock == clock)
    }

    @Test("a new turn opens from silence, however loud the last one ended", arguments: [RListeningGlowStyle.light, .dark])
    func newTurnStartsFromSilence(style: RListeningGlowStyle) {
        let meter = RListeningGlowMeter()
        let end = loud(meter, style: style)
        #expect(meter.light > 0.5)
        _ = meter.frame(listening: false, raw: 1, at: end + 1, style: style)
        let first = meter.frame(listening: true, raw: 0, at: end + 2, style: style)
        #expect(first.light == 0)
        #expect(first.heat == 0)
        #expect(meter.level == 0)
    }

    @Test("off, the meter does not follow the level (it may be Retro's voice)")
    func offDoesNotStep() {
        let meter = RListeningGlowMeter()
        let end = loud(meter, style: .light)
        let before = meter.frame(listening: false, raw: 0, at: end + 0.01, style: .light)
        let after = meter.frame(listening: false, raw: 0, at: end + 0.05, style: .light)
        #expect(before == after)
        #expect(before.light > 0.5)
    }

    @Test("the lights' clock runs on across turns, so they do not jump back to their start")
    func clockKeepsRunning() {
        let meter = RListeningGlowMeter()
        let end = loud(meter, style: .light)
        let clock = meter.clock
        _ = meter.frame(listening: false, raw: 0, at: end + 1, style: .light)
        let next = meter.frame(listening: true, raw: 0, at: end + 2, style: .light)
        #expect(next.time == clock)
    }

    @Test("an empty first layout gives a finite halo scale")
    func emptyBoxScaleIsFinite() {
        #expect(RListeningGlowLights.haloStretch(0, over: 0) == 1)
        #expect(RListeningGlowLights.haloStretch(6, over: 0).isFinite)
        #expect(abs(RListeningGlowLights.haloStretch(6, over: 300) - 1.02) < 0.0001)
    }

    @Test("only the latest halo is kept")
    func haloKeepsOne() {
        let a = CGSize(width: 302, height: 52), b = CGSize(width: 310, height: 52)
        let first = RListeningGlowSprite.halo(box: a, sigma: 10)
        #expect(RListeningGlowSprite.halo(box: a, sigma: 10) === first)
        let other = RListeningGlowSprite.halo(box: b, sigma: 10)
        #expect(RListeningGlowSprite.halo(box: b, sigma: 10) === other)
        // the first size was let go when the second replaced it
        #expect(RListeningGlowSprite.halo(box: a, sigma: 10) !== first)
    }

    @Test("fully opaque glass draws no second field")
    func opaqueGlassSkipsField() {
        var style = RListeningGlowStyle.dark
        #expect(RListeningGlowGlass.showsField(style))
        #expect(RListeningGlowGlass.showsField(.light))
        style.glass = 1
        #expect(!RListeningGlowGlass.showsField(style))
    }
}
