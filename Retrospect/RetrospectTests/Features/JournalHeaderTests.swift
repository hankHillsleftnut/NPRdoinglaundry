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
        #expect(!JournalViewModel.titleCollapsed(focused: false, draft: ""))
        #expect(JournalViewModel.titleCollapsed(focused: true, draft: ""))
        #expect(JournalViewModel.titleCollapsed(focused: true, draft: "yes. remind me"))
    }

    @Test("focus lost with a draft kept keeps it small (F503)")
    func draftKept() {
        #expect(JournalViewModel.titleCollapsed(focused: false, draft: "yes. remind me sunday"))
    }

    @Test("sent or cleared, and unfocused, it is back to rest")
    func backToRest() {
        let model = JournalViewModel(data: SampleJournalData(scenario: .full), today: SampleJournalContent.today)
        model.boxFocused = true
        model.draft = "yes. remind me sunday"
        #expect(model.titleCollapsed)
        model.boxFocused = false
        #expect(model.titleCollapsed, "unfocused, the draft still there")
        model.draft = ""
        #expect(!model.titleCollapsed)
    }

    @Test("a keyboard up for another field (the drawer's search, a sheet) never moves the title")
    func anotherFieldsKeyboard() {
        let model = JournalViewModel(data: SampleJournalData(scenario: .full), today: SampleJournalContent.today)
        model.composing = true
        #expect(!model.titleCollapsed, "the keyboard alone is not the box")
        model.composing = false
        model.boxFocused = true
        #expect(model.titleCollapsed, "the box's focus is, keyboard on screen or not (a hardware keyboard)")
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
        // nothing about the band takes the title's state: there is one height and one style
        let rest = try #require(top.style(from: .pageTop()).tint)
        #expect(rest.endOpacity == RNumber.blurEdgePeakBottom)
        #expect(rest.endOpacity < 1, "never solid (F241)")
    }
}
