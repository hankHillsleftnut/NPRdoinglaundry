import Foundation
@testable import Retrospect
import Testing

@MainActor
struct LiveFirstHomeTests {
    @Test("only the local completion day shows first home; the name is the account's, never an answer")
    func recapOnCompletionDay() {
        let today = "2026-11-03"
        #expect(LiveJournalRoot.firstHomeRecap(doneDay: today, today: today, accountName: "alex") == SetupRecap(name: "alex"))
        #expect(LiveJournalRoot.firstHomeRecap(doneDay: "2026-11-02", today: today, accountName: "alex") == nil)
        #expect(LiveJournalRoot.firstHomeRecap(doneDay: nil, today: today, accountName: "alex") == nil)
        #expect(LiveJournalRoot.firstHomeRecap(doneDay: today, today: today, accountName: nil)?.name == nil)
        #expect(LiveJournalRoot.firstHomeRecap(doneDay: today, today: today, accountName: "  ")?.name == nil)
    }

    @Test("first home forwards the account opener; the sample default remains inert")
    func drawerStaysReachable() {
        var opened = false
        let page = FirstHomePage(recap: SetupRecap.make(accountName: nil), today: "2026-11-03", openDrawer: { opened = true }, makePlayer: { _ in
            preconditionFailure("the drawer must not make a player")
        })
        #expect(page.journal.openDrawer != nil)
        page.journal.openDrawer?()
        #expect(opened)
        let sample = FirstHomePage(recap: SetupRecap.make(accountName: nil), today: "2026-11-03", makePlayer: { _ in
            preconditionFailure("the default drawer must not make a player")
        })
        #expect(sample.journal.openDrawer == nil)
    }

    @Test("a first episode that is not ready cannot open the player")
    func unreadyCardIsInert() {
        let page = FirstHomePage(recap: SetupRecap.make(accountName: nil), today: "2026-11-03", canPlay: false, makePlayer: { _ in
            Issue.record("an unready card requested a player")
            return nil
        })
        page.openPlayer()
    }
}
