import CoreGraphics
@testable import Retrospect
import SwiftUI
import Testing

/// F541 V1: the journal's title steps small to the bar's centre on focus, stays small while a draft is kept
/// (F503), and comes back once the box is empty and unfocused; the top edge follows the same progress value.
@MainActor
struct JournalHeaderTests {
    @Test("at rest the title is large; focus makes it small")
    func focused() {
        #expect(!JournalViewModel.titleCollapsed(composing: false, draft: ""))
        #expect(JournalViewModel.titleCollapsed(composing: true, draft: ""))
        #expect(JournalViewModel.titleCollapsed(composing: true, draft: "yes. remind me"))
    }

    @Test("the keyboard going down with a draft kept keeps it small (F503)")
    func draftKept() {
        #expect(JournalViewModel.titleCollapsed(composing: false, draft: "yes. remind me sunday"))
    }

    @Test("sent or cleared, and unfocused, it is back to rest")
    func backToRest() {
        let model = JournalViewModel(data: SampleJournalData(scenario: .full), today: SampleJournalContent.today)
        model.composing = true
        model.draft = "yes. remind me sunday"
        #expect(model.titleCollapsed)
        model.composing = false
        #expect(model.titleCollapsed, "keyboard down, the draft still there")
        model.draft = ""
        #expect(!model.titleCollapsed)
    }

    @Test("30 to 17, its centre on the bar's centre, the drawer's 68 untouched")
    func travel() {
        #expect(abs(RPageTitle.smallScale - 17.0 / 30.0) < 0.0001)
        // a 402 bar: the word starts at 16 + 44 + 8 = 68
        let slotMinX = RDimension.space4 + RDimension.sizeTouchTarget + RDimension.space2
        #expect(slotMinX == 68)
        let slide = RPageTitle.slide(slotMinX: slotMinX, wordWidth: 100, barWidth: 402)
        #expect(slotMinX + 100 / 2 + slide == 201)
    }

    @Test("F553: the top edge is as soft as the bottom, and stays so when the title collapses")
    func topEdge() throws {
        // 59 of status bar and the 44 bar above the thread
        let top = REdgeAnchor(outside: 103, inset: 0)
        #expect(top.height(.top) == 103 + RDimension.blurEdgeClearTop, "F556: clear where the first row rests")
        #expect(top.height(.top, collapse: 1) == top.height(.top), "no shortening")
        let rest = try #require(top.style(from: .pageTop(), collapse: 0).tint)
        let small = try #require(top.style(from: .pageTop(), collapse: 1).tint)
        #expect(rest.endOpacity == RNumber.blurEdgePeakBottom)
        #expect(small == rest, "no hardening under the small word")
        #expect(rest.endOpacity < 1, "never solid (F241)")
    }
}
