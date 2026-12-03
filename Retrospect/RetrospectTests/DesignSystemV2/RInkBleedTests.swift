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

    @Test("lands over-inked and soft, shows in 80 ms, the softness gone by 280, dry by 560: Hedvig as drawn (F550)")
    func look() {
        #expect(RInkBleed.duration == 0.56)
        let landing = RInkBleed.look(at: 0)
        #expect(landing.opacity == 0)
        #expect(landing.stroke == 0.75)
        #expect(landing.blur == 0.55)
        #expect(RInkBleed.look(at: 0.08 / 0.56).opacity == 1)
        #expect(RInkBleed.look(at: 0.5).blur < 0.0001)
        #expect(RInkBleed.look(at: 0.5).stroke > 0)
        #expect(RInkBleed.look(at: 1) == RInkBleed.Look(opacity: 1, stroke: 0, blur: 0), "no resting ink")
    }

    @Test("the ink thins all the way down: the last wet frames are a hair off dry, so nothing steps at the end")
    func noStepAtTheEnd() {
        var last = RInkBleed.look(at: 0).stroke
        for step in 1 ... 56 {
            let stroke = RInkBleed.look(at: CGFloat(step) / 56).stroke
            #expect(stroke <= last, "never thicker again")
            last = stroke
        }
        #expect(RInkBleed.look(at: 0.99).stroke < 0.001, "one frame from dry the outline is under a thousandth of a point")
    }

    @Test("a reply of several lines dries line by line, 60 ms apart, held at six lines")
    func staggeredByLine() {
        #expect(RInkBleed.progress(elapsed: 0, line: 0) == 0)
        #expect(RInkBleed.progress(elapsed: 0.28, line: 0) == 0.5)
        #expect(RInkBleed.progress(elapsed: 0.56, line: 0) == 1)
        // the second line starts 60 ms after the first, the third 120
        #expect(RInkBleed.progress(elapsed: 0.06, line: 1) == 0)
        #expect(abs(RInkBleed.progress(elapsed: 0.34, line: 1) - 0.5) < 0.0001)
        #expect(RInkBleed.progress(elapsed: 0.12, line: 2) == 0)
        #expect(RInkBleed.progress(elapsed: 0.28, line: 0) > RInkBleed.progress(elapsed: 0.28, line: 1))
        // past six lines they arrive together, and everything is dry by the end of the window
        #expect(RInkBleed.progress(elapsed: 0.5, line: 6) == RInkBleed.progress(elapsed: 0.5, line: 40))
        #expect(abs(RInkBleed.window - (0.56 + 6 * 0.06)) < 0.0001)
        for line in [0, 1, 5, 6, 40] {
            #expect(RInkBleed.progress(elapsed: RInkBleed.window, line: line) == 1)
        }
        #expect(RInkBleed.progress(elapsed: -1, line: 0) == 0, "a clock a frame behind never reads past the landing")
    }

    @Test("only what is new bleeds: appended words are wet, what was there stays dry")
    func appended() {
        var ledger = RInkLedger("three things")
        #expect(ledger.pieces == [.init(text: "three things", start: nil)])
        #expect(ledger.driesAt == nil)
        ledger.take("three things show up", at: 10)
        #expect(ledger.pieces == [.init(text: "three things", start: nil), .init(text: " show up", start: 10)])
        #expect(ledger.driesAt == 10 + RInkBleed.window)
        ledger.take("three things show up", at: 11)
        #expect(ledger.pieces.count == 2, "the same text again changes nothing")
    }

    @Test("the reply that takes the acknowledgement's place bleeds whole, from its first frame")
    func replaced() {
        let ledger = RInkLedger("noted.")
        // the pass before the change is noted already draws the reply wet: it never shows dry for a frame
        let drawn = ledger.taking("third night in a row.", at: 20)
        #expect(drawn.pieces == [.init(text: "third night in a row.", start: 20)])
        #expect(drawn.text == "third night in a row.")
        #expect(ledger.pieces == [.init(text: "noted.", start: nil)], "the ledger itself is unchanged until the change is noted")
        #expect(ledger.taking("noted.", at: 20) == ledger)
    }

    @Test("words streamed faster than the settle each keep their own clock: none snaps dry when the next arrives")
    func streamedFast() {
        var ledger = RInkLedger("")
        ledger.take("three", at: 0)
        ledger.take("three things", at: 0.1)
        ledger.take("three things show", at: 0.2)
        let starts = ledger.pieces.map { $0.start }
        let words = ledger.pieces.map { $0.text }.joined()
        #expect(starts == [nil, 0, 0.1, 0.2])
        #expect(words == "three things show")
        // 300 ms in, the first word is still drying on its own start, not cut short by the two after it
        #expect(RInkBleed.progress(elapsed: 0.3 - 0, line: 0) < 1)
        #expect(RInkBleed.progress(elapsed: 0.3 - 0.2, line: 0) < RInkBleed.progress(elapsed: 0.3 - 0, line: 0))
        // what has dried folds back into plain text; what is wet stays marked
        ledger.settle(at: 0.05 + RInkBleed.window)
        #expect(ledger.pieces == [.init(text: "three", start: nil), .init(text: " things", start: 0.1), .init(text: " show", start: 0.2)])
        #expect(ledger.driesAt == 0.2 + RInkBleed.window)
        ledger.settle(at: 0.2 + RInkBleed.window)
        #expect(ledger.pieces == [.init(text: "three things show", start: nil)])
        #expect(ledger.driesAt == nil, "all dry: the frame clock stops")
    }
}
