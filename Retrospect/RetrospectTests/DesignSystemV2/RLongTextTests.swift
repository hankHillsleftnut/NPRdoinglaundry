import Foundation
@testable import Retrospect
import Testing

struct RLongTextTests {
    @Test("long text starts at 300 whitespace-separated words")
    func thresholdAndWhitespace() {
        #expect(!RLongText.isLong(Array(repeating: "word", count: 299).joined(separator: " ")))
        #expect(RLongText.isLong(Array(repeating: "word", count: 300).joined(separator: " ")))
        #expect(RLongText.words(in: "  one\t two\n\nthree  ") == 3)
        #expect(RLongText.words(in: " \n\t") == 0)
    }

    @Test("the line groups the count and names the kind")
    func labels() {
        let text = Array(repeating: "words", count: 4200).joined(separator: " ")
        #expect(RLongText.label(words: RLongText.words(in: text)) == "long note · 4,200 words")
        #expect(RLongText.label(words: 1) == "long note · 1 word")
        #expect(RLongText.label(words: 4200, kind: "transcript") == "transcript · 4,200 words")
    }

    @Test("the composer's pill draws the kind, then the count quieter: the two halves are the spoken line")
    func kindThenCount() {
        #expect(RLongText.count(words: 4200) == " · 4,200 words")
        #expect(RLongText.count(words: 1) == " · 1 word")
        for kind in ["long note", "transcript"] {
            #expect(kind + RLongText.count(words: 312) == RLongText.label(words: 312, kind: kind))
        }
    }

    @Test("F565: the composer's pill is concentric in the 56 box, hard left, and hugs its words")
    @MainActor func composerPill() throws {
        let box = RDimension.sizeControlSmall + 2 * RDimension.space3 // RVoiceComposer's rest height
        // as far from the box's top and bottom as from its leading edge
        #expect(RLongTextCard.composerPill + 2 * RLongTextCard.composerInset == box)
        // concentric: the pill's corner is the box's corner, less the gap between them (founder 9 Dec: squircles)
        #expect(RLongTextCard.composerPillRadius == RDimension.radiusComposer - RLongTextCard.composerInset)
        #expect(RLongTextCard.composerPillRadius < RLongTextCard.composerPill / 2, "a squircle, not a pill")
        // the rows inside keep the 44 touch target; the trim is what brings the pill down to its height
        #expect(RDimension.sizeTouchTarget + 2 * RLongTextCard.composerTrim == RLongTextCard.composerPill)
        // the pill steps back out of the box's text padding, so that padding has to be the one the box really uses
        #expect(RLongTextCard.composerBoxPadding == RDimension.space5)
        let composer = try String(
            contentsOf: ReleaseRouteTableTests.appRoot.appendingPathComponent("DesignSystemV2/Components/RVoiceComposer.swift"),
            encoding: .utf8
        )
        #expect(composer.contains(".padding(.leading, isWriting ? page?.margin ?? Self.leadingInset : Self.leadingInset)"))
        #expect(RVoiceComposer.leadingInset == RDimension.space5)
        #expect(composer.contains("restHeight: RDimension.sizeControlSmall + 2 * RDimension.space3"))
        // only the composer's pill hugs; a sent note's bubble still fills its width
        #expect(RLongTextCard.labelMaxWidth(.composer) == nil)
        #expect(RLongTextCard.labelMaxWidth(.message) == .infinity)
    }

    @Test("the composer's count is quieter, and full strength with Increase Contrast")
    func countContrast() {
        #expect(RLongTextCard.countIsQuiet(variant: .composer, increasedContrast: false))
        #expect(!RLongTextCard.countIsQuiet(variant: .composer, increasedContrast: true))
        #expect(!RLongTextCard.countIsQuiet(variant: .message, increasedContrast: false))
    }

    @Test("the pill's inset follows the composer's own inset")
    func pillFollowsComposerInset() {
        #expect(RLongTextCard.composerBoxPadding == RVoiceComposer.leadingInset)
        #expect(RLongTextCard.composerInset - RLongTextCard.composerBoxPadding == RDimension.space2 - RDimension.space5)
    }
}
