import Foundation
@testable import Retrospect
import Testing

@MainActor
struct FirstHomeTests {
    @Test("the name is the account's first name; blank or missing means no name")
    func nameFromTheAccount() {
        #expect(SetupRecap.make(accountName: "Sam").name == "sam")
        #expect(SetupRecap.make(accountName: "  Sam ").name == "sam")
        #expect(SetupRecap.make(accountName: "Mary Ann").name == "mary ann")
        // Apple private relay or an id in place of a name: no name, so "welcome."
        #expect(SetupRecap.make(accountName: "x7k2qz@privaterelay.appleid.com").name == nil)
        #expect(SetupRecap.make(accountName: "001234.abcd").name == nil)
        #expect(SetupRecap.make(accountName: "  -  ").name == nil)
        #expect(FirstDay.welcome(name: SetupRecap.make(accountName: nil).name) == "welcome.")
        #expect(FirstDay.welcome(name: SetupRecap.make(accountName: "SAM").name) == "welcome, sam.")
        #expect(SetupRecap.make(accountName: "").name == nil)
        #expect(SetupRecap.make(accountName: nil).name == nil)
    }

    @Test("Paper's still words (1FJJ-0, 1FJO-0, 1FJN-0, 1FJI-0) and the card's new title")
    func paperCopy() {
        #expect(FirstDay.welcome(name: SetupRecap.paper.name) == "welcome, sam.")
        #expect(FirstDay.welcome(name: nil) == "welcome.")
        #expect(FirstDay.welcomeLine == "this is your journal. say anything, any time; i'll keep it and find the threads.")
        #expect(FirstDay.recapTitle == "here's what we learned about you")
        #expect(FirstDay.cardTitle == "your first episode is ready")
        #expect(FirstDay.paperCardLine == "the week you started · 2 min")
    }

    @Test("the learned list is what Retro understood, area by area; quiet areas and nothing read leave it empty")
    func learnedFromUnderstanding() {
        let answer = Flows.KnownAnswer(
            id: "a", question: "q", answer: " works on the app ", howSure: Flows.HowSure(words: "fairly sure", level: 3), restsOn: 2
        )
        let known = Flows.WhatIKnow(changedThisWeek: nil, areas: [
            Flows.KnownArea(id: "work", title: "work", answers: [answer], quietLine: nil),
            Flows.KnownArea(id: "family", title: "family", answers: [], quietLine: "i don't know much yet"),
        ])
        #expect(FirstDayLearned.areas(from: known) == [.init(title: "work", lines: ["works on the app"])])
        #expect(FirstDayLearned.areas(from: nil).isEmpty)
        let learned = FirstDayLearned()
        #expect(learned.areas.isEmpty)
        learned.set(known)
        #expect(learned.areas.count == 1)
    }

    @Test("F345 (B54): the brain's letter, when the server sends one, is the whole card; a server that sends none keeps the areas")
    func theLetterWinsWhenSent() throws {
        let answer = Flows.KnownAnswer(id: "a", question: "q", answer: "works on the app", howSure: Flows.HowSure(words: "fairly sure", level: 3), restsOn: 2)
        let areas = [Flows.KnownArea(id: "work", title: "work", answers: [answer], quietLine: nil)]
        let withLetter = Flows.WhatIKnow(changedThisWeek: nil, areas: areas, letter: ["You're building your own product.", "You're in london for now."])
        #expect(FirstDayLearned.areas(from: withLetter) == [
            .init(title: "who you are", lines: ["You're building your own product.", "You're in london for now."]),
        ])
        #expect(FirstDayLearned.areas(from: Flows.WhatIKnow(changedThisWeek: nil, areas: areas)) == [.init(title: "work", lines: ["works on the app"])])

        // on the wire: `letter` is optional (an older server leaves it out), and blank paragraphs are dropped
        let old = #"{"asOf":"2026-11-16","moved":{"since":null,"answersChanged":0},"areas":[]}"#
        let new = #"{"asOf":"2026-11-16","moved":{"since":null,"answersChanged":0},"areas":[],"letter":{"paragraphs":[" one. ","","two."],"answerIds":["a"]}}"#
        let decoder = JSONDecoder()
        let before = try decoder.decode(Backend.You.Understanding.self, from: Data(old.utf8))
        let after = try decoder.decode(Backend.You.Understanding.self, from: Data(new.utf8))
        #expect(before.letter == nil && Flows.YouWords.understanding(before).letter.isEmpty)
        #expect(Flows.YouWords.understanding(after).letter == ["one.", "two."])
    }

    @Test("the shell's floating player steps aside on the journal tab during first home only")
    func oneMiniPlayerOnFirstHome() {
        #expect(!ShellModel.floatingMiniPlayerAllowed(selection: .journal, firstHomeShowing: true))
        #expect(ShellModel.floatingMiniPlayerAllowed(selection: .podcasts, firstHomeShowing: true))
        #expect(ShellModel.floatingMiniPlayerAllowed(selection: .journal, firstHomeShowing: false))
        let model = ShellModel()
        #expect(!model.firstHomeShowing)
        model.setFirstHome(true)
        #expect(model.firstHomeShowing)
    }

    @Test("the ready card pops once: not when it isn't asked, never again after it played")
    func popsOnce() {
        #expect(RFirstEpisodeReadyCard.shouldPop(celebrate: true, celebrated: false))
        #expect(!RFirstEpisodeReadyCard.shouldPop(celebrate: true, celebrated: true))
        #expect(!RFirstEpisodeReadyCard.shouldPop(celebrate: false, celebrated: false))
    }

    @Test("without a first day the journal is JR-1 as before: no first day, a working drawer")
    func journalUnchangedWithoutFirstDay() {
        let model = JournalViewModel(data: SampleJournalData(scenario: .full), today: SampleJournalContent.today)
        #expect(model.firstDay == nil)
        #expect(model.openDrawer != nil)
        let container = JournalPageContainer(today: SampleJournalContent.today)
        #expect(container.firstDay == nil)
        #expect(container.openDrawer != nil)
        // the brief card's other states keep their play and labels
        #expect(RBriefCard.hasPlay(.rest))
        #expect(!RBriefCard.hasPlay(.firstEpisodeMaking(line: "", progress: 0)))
        #expect(RBriefCard.label(date: "tue 21 oct", length: "2 min", state: .rest) == "tue 21 oct · 2 min")
    }

    @Test("the first day's celebration reaches the ready card")
    func celebrateForwarded() {
        let state = RBriefCard.State.firstEpisodeReady(line: FirstDay.paperCardLine, celebrate: true)
        guard case let .firstEpisodeReady(_, celebrate) = state else {
            Issue.record("not the ready state")
            return
        }
        #expect(celebrate)
        #expect(RBriefCard.State.firstEpisodeReady(line: "") == .firstEpisodeReady(line: "", celebrate: false))
    }

    @Test("PC.live.mini: hiding the first-day tab with no sheet of its own up never touches the shared player")
    func hidingTheTabLeavesTheEpisodePlaying() {
        #expect(!FirstHomePage.pausesOnClose(ownSheet: false))
        // its own tease still stops when the page goes
        #expect(FirstHomePage.pausesOnClose(ownSheet: true))
    }
}
