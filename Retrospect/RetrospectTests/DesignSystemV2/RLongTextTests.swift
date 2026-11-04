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
}
