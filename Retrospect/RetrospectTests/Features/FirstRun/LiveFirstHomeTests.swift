import Foundation
@testable import Retrospect
import Testing

@MainActor
struct LiveFirstHomeTests {
    @Test("only the local completion day shows the person's own recap")
    func recapOnCompletionDay() {
        let answers: [Flows.QuestionKey: String] = [.namePlace: "alex, in london.", .thisWeek: "ship the app"]
        let today = "2026-11-03"
        #expect(LiveJournalRoot.firstHomeRecap(doneDay: today, today: today, answers: answers) == SetupRecap.make(answers: answers))
        #expect(LiveJournalRoot.firstHomeRecap(doneDay: "2026-11-02", today: today, answers: answers) == nil)
        #expect(LiveJournalRoot.firstHomeRecap(doneDay: nil, today: today, answers: answers) == nil)
        let empty = LiveJournalRoot.firstHomeRecap(doneDay: today, today: today, answers: [:])
        #expect(empty?.lines == [])
        #expect(empty?.name == nil)
    }

    @Test("first home forwards the account opener; the sample default remains inert")
    func drawerStaysReachable() {
        var opened = false
        let page = FirstHomePage(recap: SetupRecap.make(answers: [:]), today: "2026-11-03", openDrawer: { opened = true }, makePlayer: { _ in
            preconditionFailure("the drawer must not make a player")
        })
        #expect(page.journal.openDrawer != nil)
        page.journal.openDrawer?()
        #expect(opened)
        let sample = FirstHomePage(recap: SetupRecap.make(answers: [:]), today: "2026-11-03", makePlayer: { _ in
            preconditionFailure("the default drawer must not make a player")
        })
        #expect(sample.journal.openDrawer == nil)
    }

    @Test("a first episode that is not ready cannot open the player")
    func unreadyCardIsInert() {
        let page = FirstHomePage(recap: SetupRecap.make(answers: [:]), today: "2026-11-03", canPlay: false, makePlayer: { _ in
            Issue.record("an unready card requested a player")
            return nil
        })
        page.openPlayer()
    }
}
