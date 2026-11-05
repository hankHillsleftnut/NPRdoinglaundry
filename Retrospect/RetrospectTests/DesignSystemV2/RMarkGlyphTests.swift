@testable import Retrospect
import SwiftUI
import Testing

/// W20: the force-update page's mark carries the glyph at the header's glyph-to-disc share.
struct RMarkGlyphTests {
    @Test("the glyph disc is the 38 mark")
    func size() {
        #expect(RMark(style: .glyphDisc).size == RDimension.sizeMark)
    }
}
