@testable import Retrospect
import SwiftUI
import Testing
import UIKit

/// F505 / F507 / F543: Retro's replies in Hedvig 17/25 at optical size 17, landing with "a bit more" ink bleed.
@MainActor
struct RInkBleedTests {
    @Test("Hedvig 17 / 25 at optical size 17, the person's own size")
    func type() throws {
        let style = RTextStyle.retroReading
        #expect(style.size == RDimension.fontSizeBody)
        #expect(abs(style.leading * style.size - 25) < 0.001)
        guard case let .reading(opticalSize) = style.family else {
            Issue.record("Retro's replies are Hedvig at a reading optical size")
            return
        }
        #expect(opticalSize == 17)
        let font = try #require(RFamily.display(opticalSize: 17, size: 17), "the Hedvig file is registered")
        #expect(font.fontName.hasPrefix("HedvigLettersSerif"))
        let axes = (CTFontCopyVariation(font as CTFont) as? [Int: Double]) ?? [:]
        #expect(axes[RFamily.opticalSizeAxis] == 17)
    }

    @Test("lands over-inked and soft, shows in 80 ms, the softness gone by 280, dry by 560")
    func look() {
        #expect(RInkBleed.duration == 0.56)
        let landing = RInkBleed.look(at: 0)
        #expect(landing.opacity == 0)
        #expect(landing.stroke == RInkBleed.rest + 0.75)
        #expect(landing.blur == 0.55)
        #expect(RInkBleed.look(at: 0.08 / 0.56).opacity == 1)
        #expect(RInkBleed.look(at: 0.5).blur < 0.0001)
        #expect(RInkBleed.look(at: 0.5).stroke > RInkBleed.rest)
        #expect(RInkBleed.look(at: 1) == RInkBleed.Look(opacity: 1, stroke: RInkBleed.rest, blur: 0))
    }

    @Test("only what is new bleeds: appended words are new, a replaced line is all new")
    func split() {
        #expect(RRetroInk.split(old: "three things", new: "three things show up") == ("three things", " show up"))
        #expect(RRetroInk.split(old: "noted.", new: "third night in a row.") == ("", "third night in a row."))
        #expect(RRetroInk.split(old: "same", new: "same") == ("same", ""))
    }
}
