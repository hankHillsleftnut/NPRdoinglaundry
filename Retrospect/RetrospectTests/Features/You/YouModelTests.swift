import Foundation
@testable import Retrospect
import Testing

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct YouModelTests {
    private func asked(_ question: String) async -> YouModel {
        let model = YouModel(data: SampleYou())
        model.query = question
        await model.ask()
        return model
    }

    @Test("at rest: the question waiting is about sam")
    func atRest() async {
        let model = YouModel(data: SampleYou())
        #expect(model.phase == .rest)
        await model.load()
        #expect(model.atRest.questionAbout == "sam")
    }

    @Test("asking Paper's question finds Paper's answer, in place", arguments: [
        "when do i sleep best?", "When do I sleep best", "  when do i sleep best?? ",
    ])
    func found(question: String) async {
        let model = await asked(question)
        #expect(model.answer == SampleYou.sleepAnswer)
        #expect(model.sources.map(\.id) == [1, 2, 3])
        #expect(model.secondLine != nil)
        #expect(model.offersOnlyCertain)
    }

    @Test("anything else finds nothing: no guess, no sources, no switch")
    func nothing() async {
        let model = await asked(SampleYou.unansweredQuestion)
        #expect(model.answer?.kind == .abstained)
        #expect(model.sources.isEmpty)
        #expect(model.secondLine != nil)
        #expect(!model.offersOnlyCertain)
    }

    @Test("asking again from an answer replaces it with the new one (never back to the map)")
    func reask() async {
        let model = await asked(SampleYou.sleepQuestion)
        model.query = SampleYou.unansweredQuestion
        await model.ask()
        #expect(model.answer == SampleYou.nothingFound)
    }

    @Test("the same question asked twice: only the latest answer lands, whichever returns first", arguments: [false, true])
    func latestSubmissionWins(newerReturnsFirst: Bool) async {
        let data = SteppedYou()
        let model = YouModel(data: data)
        model.query = SampleYou.sleepQuestion
        let first = Task { await model.ask() }
        await data.waitForPending(1)
        let second = Task { await model.ask() }
        await data.waitForPending(2)
        if newerReturnsFirst {
            data.reply(at: 1, SampleYou.sleepAnswer)
            data.reply(at: 0, SampleYou.nothingFound)
        } else {
            data.reply(at: 0, SampleYou.nothingFound)
            data.reply(at: 1, SampleYou.sleepAnswer)
        }
        await first.value
        await second.value
        #expect(model.phase == .answered(SampleYou.sleepAnswer))
    }

    @Test("an empty field asks nothing")
    func empty() async {
        let model = await asked("   ")
        #expect(model.phase == .rest)
    }

    @Test("only what's certain hides the guess and the source that only backs it")
    func onlyCertain() async {
        let model = await asked(SampleYou.sleepQuestion)
        model.onlyCertain = true
        #expect(model.secondLine == nil)
        #expect(model.sources.map(\.id) == [1, 2])
    }

    @Test("clearing goes back to the map and resets the switch")
    func clear() async {
        let model = await asked(SampleYou.sleepQuestion)
        model.onlyCertain = true
        model.clear()
        #expect(model.phase == .rest)
        #expect(model.query.isEmpty)
        #expect(!model.onlyCertain)
    }

    @Test("only the journal source opens a page (YO-3); the others open nothing yet")
    func sourcePages() {
        #expect(SampleYou.sleepAnswer.sources.map(\.open) == [nil, .entry(id: SampleYou.sleepEntry.id), nil])
    }

    @Test("citations: unicode superscripts as Paper writes them, words not links (the source rows are the way in)")
    func citations() {
        #expect(AnswerCard.superscript(1) == "¹")
        #expect(AnswerCard.superscript(12) == "¹²")
        #expect(AnswerCard.written(SampleYou.sleepAnswer.headline) == "after days you run¹, and when work stops before 9².")
    }

    @Test("YO-1 and YO-2 are registered with their states")
    func registered() {
        #expect(ScreenRegistry.screen("YO-1")?.states == ["rest"])
        #expect(ScreenRegistry.screen("YO-2")?.states == ["found", "nothing"])
    }

    @Test("a named orb opens priya's sheet (the one person drawn); still true keeps it and closes")
    func node() async {
        let data = SampleYou()
        let model = YouModel(data: data)
        await model.openNode(ref: SampleYou.priya.ref)
        #expect(model.sheetOpen)
        #expect(model.node == SampleYou.priya)
        #expect(model.node?.header == "person · priya")
        await model.answer(.stillTrue)
        #expect(!model.sheetOpen)
        #expect(model.node == SampleYou.priya)
        #expect(data.answered[SampleYou.priya.id] == .stillTrue)
        await model.answer(.stillTrue)
        #expect(data.answerCount == 1)
    }

    @Test("YO-4 is registered with its drawn state")
    func nodeRegistered() {
        #expect(ScreenRegistry.screen("YO-4")?.states == ["person"])
    }

    @Test("VoiceOver reads each citation as 'source n', never a bare superscript")
    func spokenCitations() {
        let answer = SampleYou.sleepAnswer
        #expect(AnswerCard.spoken(answer.headline, answer.secondLine) ==
            "what i found. after days you run, source 1, and when work stops before 9, source 2. a guess: weekends help less than you think, source 3.")
        #expect(AnswerCard.spoken(answer.headline, nil) == "what i found. after days you run, source 1, and when work stops before 9, source 2.")
    }

    @Test("the title bar carries Paper's 'list' pill, then your picture (1G7Y-0)")
    func trailing() {
        #expect(YouPage.trailing == [.list, .picture])
    }
}
