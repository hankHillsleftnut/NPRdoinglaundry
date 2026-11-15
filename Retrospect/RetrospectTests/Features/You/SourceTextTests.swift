import Foundation
@testable import Retrospect
import Testing

/// Change 23 (F103): a source page reads markdown as headings and text; no raw "#", "[]" or "**".
@Suite(.timeLimit(.minutes(1)))
struct SourceTextTests {
    private func plain(_ text: String) -> [String] {
        SourceText.blocks(text).map(\.plain)
    }

    @Test("the sample document: headings are headings, and no mark is left in any line")
    func noRawMarks() {
        let blocks = SourceText.blocks(SampleYou.moveNotesText)
        let headings = blocks.compactMap { block -> String? in
            if case let .heading(level, text) = block {
                return "\(level) \(String(text.characters))"
            }
            return nil
        }
        #expect(headings == ["1 Notes before the move", "2 Kitchen", "2 Friday", "4 Left to decide"])
        for block in blocks {
            let line = block.plain
            #expect(!line.contains("#"), "\(line)")
            #expect(!line.contains("**"), "\(line)")
            #expect(!line.contains("[]"), "\(line)")
            #expect(!line.contains("]("), "\(line)")
            #expect(!line.contains("!["), "\(line)")
            #expect(!line.contains("`"), "\(line)")
            #expect(!line.contains("|"), "\(line)")
            #expect(!line.contains("data:"), "\(line)")
        }
        #expect(blocks.contains(.rule))
        #expect(blocks.count == 18)
    }

    @Test("lists: bullets, numbers as written, task boxes, and a nested row one level in")
    func lists() {
        let blocks = SourceText.blocks("- [x] wrap the knives\n- [ ] kettle\n* plain\n  - nested\n12) twelve\n[ ] bare box\n+ plus")
        #expect(blocks == [
            .item(marker: .box(done: true), depth: 0, text: "wrap the knives"),
            .item(marker: .box(done: false), depth: 0, text: "kettle"),
            .item(marker: .bullet, depth: 0, text: "plain"),
            .item(marker: .bullet, depth: 1, text: "nested"),
            .item(marker: .number("12."), depth: 0, text: "twelve"),
            .item(marker: .box(done: false), depth: 0, text: "bare box"),
            .item(marker: .bullet, depth: 0, text: "plus"),
        ])
    }

    @Test("inside a line: strong, emphasis and code are read; a link keeps only its words; brackets that aren't markdown stay")
    func inline() {
        let line = SourceText.inline("**Nothing** goes in *the* van; see [directions](https://example.com/a_(b)) and `tape`")
        #expect(String(line.characters) == "Nothing goes in the van; see directions and tape")
        #expect(line.runs.contains { $0.inlinePresentationIntent == .stronglyEmphasized })
        #expect(line.runs.contains { $0.inlinePresentationIntent == .emphasized })
        #expect(line.runs.contains { $0.inlinePresentationIntent == .code })
        #expect(line.runs.allSatisfy { $0.link == nil })
        #expect(plain("use \"[name] feedback\" here") == ["use \"[name] feedback\" here"])
        #expect(plain("2 * 3 * 4 and snake_case_name") == ["2 * 3 * 4 and snake_case_name"])
    }

    @Test("plain text comes through line by line; empty lines, lone marks and reference definitions are not text")
    func plainText() {
        #expect(plain("First line.\nSecond line.\n\n\n#\n   \nThird.") == ["First line.", "Second line.", "Third."])
        #expect(plain("[1]: https://example.com\n![alt](x.png)\n[]\n[](x)").isEmpty)
        #expect(plain("").isEmpty)
        #expect(SourceText.blocks("#hashtag is not a heading") == [.paragraph("#hashtag is not a heading")])
    }

    @Test("quotes, rules, code fences (closed or not) and table rows")
    func otherBlocks() {
        #expect(SourceText.blocks("> said\n---\n***\n```\nlet a = 1 # not a heading\n```\n| a | b |\n|---|:-:|\n| 1 | 2 |") == [
            .quote("said"), .rule, .rule, .code("let a = 1 # not a heading"), .paragraph("a · b"), .paragraph("1 · 2"),
        ])
        #expect(SourceText.blocks("```\nnever closed") == [.code("never closed")])
    }

    @Test("a long document is read quickly and into many small blocks")
    func long() {
        let text = SampleYou.longDocument.words
        #expect(text.count > 50000)
        let clock = ContinuousClock()
        var blocks: [SourceText.Block] = []
        let took = clock.measure { blocks = SourceText.blocks(text) }
        #expect(blocks.count == 60 * 8)
        // read off the main thread, once; the bar is that it never holds a page for a noticeable time
        #expect(took < .seconds(2), "\(took)")
    }
}
