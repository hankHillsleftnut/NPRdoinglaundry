//
//  BriefDockTests.swift
//  B.brief-dock (change 55, option 2 · F168 F169): the brief card docks to its 56 pt pinned reminder while
//  you type, as it already does on scroll; on play it is the mini player.
//
@testable import Retrospect
import Testing

@MainActor
struct BriefDockTests {
    private func loaded() async -> JournalViewModel {
        let model = JournalViewModel(data: SampleJournalData(scenario: .full), today: SampleJournalContent.today)
        await model.load()
        model.threadFits = false
        model.collapsed = false
        return model
    }

    @Test("at rest, at the bottom of the thread, the brief is the big card")
    func rest() async {
        let model = await loaded()
        #expect(!model.briefCollapsed)
    }

    @Test("words in the box dock it; an empty box gives it back")
    func typingDocks() async {
        let model = await loaded()
        model.draft = "on the walk home"
        #expect(model.briefCollapsed)
        model.draft = ""
        #expect(!model.briefCollapsed)
    }

    @Test("the writing page open docks it, even before the first word")
    func pageDocks() async {
        let model = await loaded()
        model.pageOpen = true
        #expect(model.isWriting)
        #expect(model.briefCollapsed)
    }

    @Test("scrolling up still docks it")
    func scrollDocks() async {
        let model = await loaded()
        model.collapsed = true
        #expect(model.briefCollapsed)
    }

    @Test("the keyboard up for the box keeps it docked after a send empties the box")
    func keyboardDocks() async {
        let model = await loaded()
        model.composing = true
        #expect(model.briefCollapsed)
        model.composing = false
        #expect(!model.briefCollapsed)
    }
}
