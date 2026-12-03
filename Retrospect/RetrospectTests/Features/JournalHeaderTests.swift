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
        #expect(abs(RJournalTitle.smallScale - 17.0 / 30.0) < 0.0001)
        // a 402 bar: the word starts at 16 + 44 + 8 = 68
        let slotMinX = RDimension.space4 + RDimension.sizeTouchTarget + RDimension.space2
        #expect(slotMinX == 68)
        let slide = RJournalTitle.slide(slotMinX: slotMinX, wordWidth: 100, barWidth: 402)
        #expect(slotMinX + 100 / 2 + slide == 201)
    }

    @Test("the top band shortens by 12 and turns near-solid to just under the bar, never solid")
    func topEdge() throws {
        // 59 of status bar and the 44 bar above the thread
        let top = REdgeAnchor(outside: 103, inset: 0)
        let rest = top.height(.top)
        #expect(top.height(.top, collapse: 0) == rest)
        #expect(top.height(.top, collapse: 1) == rest - RDimension.space3)
        #expect(top.height(.top, collapse: 1.02) == rest - RDimension.space3, "a spring's overshoot is held")
        #expect(top.height(.bottom, collapse: 1) == top.height(.bottom), "only the top edge follows")

        let restTint = try #require(top.style(from: .pageTop(), collapse: 0).tint)
        let small = top.style(from: .pageTop(), collapse: 1)
        let smallTint = try #require(small.tint)
        #expect(restTint.endOpacity == RNumber.blurEdgePeak)
        #expect(smallTint.endOpacity == 0.95)
        #expect(smallTint.endOpacity < 1, "never solid (F241)")
        // near-solid from the screen's top down to 12 above the bar's foot (y 91)
        let band = small.band
        let solidFromTop = band - smallTint.solidFrom.resolved(in: band) * band
        #expect(abs(solidFromTop - (103 - RDimension.space3)) < 0.001)
        // halfway, halfway
        let half = top.style(from: .pageTop(), collapse: 0.5)
        #expect(abs(half.band - (rest - RDimension.space3 / 2)) < 0.001)
    }
}
