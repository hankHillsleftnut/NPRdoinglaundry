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
        #expect(model.sources.map(\.number) == [1, 2, 3])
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
        var instant = ContinuousClock.now
        let model = YouModel(data: SampleYou(), now: { instant })
        model.query = SampleYou.sleepQuestion
        await model.ask()
        instant += .milliseconds(600)
        model.query = SampleYou.unansweredQuestion
        await model.ask()
        #expect(model.answer == SampleYou.nothingFound)
    }

    @Test("different questions: only the latest answer lands, whichever returns first", arguments: [false, true])
    func latestSubmissionWins(newerReturnsFirst: Bool) async {
        let data = SteppedYou()
        var instant = ContinuousClock.now
        let model = YouModel(data: data, now: { instant })
        model.query = SampleYou.sleepQuestion
        let first = Task { await model.ask() }
        await data.waitForPending(1)
        instant += .milliseconds(600)
        model.query = SampleYou.unansweredQuestion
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
        #expect(model.sources.map(\.number) == [1, 2])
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

    @Test("citations: small figures after the punctuation, words not links (the source rows are the way in)")
    func citations() {
        #expect(AnswerText.plain(SampleYou.sleepAnswer.headline) == "after days you run,\u{00A0}1 and when work stops before 9.\u{00A0}2")
    }

    @Test("YO-1 and YO-2 are registered with their states")
    func registered() {
        #expect(ScreenRegistry.screen("YO-1")?.states == ["rest", "live"])
        #expect(ScreenRegistry.screen("YO-2")?.states == ["found", "nothing", "offline", "spent", "cited", "empty", "searching", "sources", "live", "failed", "needsPlan"])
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

extension YouModelTests {
    @Test func rapidAndDuplicateSubmissionsDoNotSpendAgain() async {
        let data = SteppedYou()
        var instant = ContinuousClock.now
        let model = YouModel(data: data, now: { instant })
        model.query = "first"
        let first = Task { await model.ask() }
        await data.waitForPending(1)
        instant += .milliseconds(100)
        model.query = "second"
        await model.ask()
        #expect(data.calls == 1)
        instant += .seconds(1)
        model.query = "  first  "
        await model.ask()
        #expect(data.calls == 1)
        data.reply(at: 0, SampleYou.sleepAnswer)
        await first.value
        #expect(model.answer == SampleYou.sleepAnswer)
    }

    @Test func retryUsesSubmittedWordsAndOnlyRetryableFailures() async {
        let data = SteppedYou()
        let model = YouModel(data: data)
        model.query = "original"
        let first = Task { await model.ask() }
        await data.waitForPending(1)
        data.fail(at: 0, .offline)
        await first.value
        #expect(model.phase == .failed(.offline, previous: nil))
        model.query = "edited but not submitted"
        let retry = Task { await model.retry() }
        await data.waitForPending(2)
        #expect(data.questions == ["original", "original"])
        data.fail(at: 1, .spent(retryAfter: 3600))
        await retry.value
        await model.retry()
        #expect(data.calls == 2)
        #expect(model.phase == .failed(.spent(retryAfter: 3600), previous: nil))
    }

    @Test("PW.everyone: a question refused for want of a plan is kept, never retried by itself, and asked again as typed once a plan is confirmed")
    func askedAgainAfterAPlan() async {
        let data = SteppedYou()
        let model = YouModel(data: data)
        model.query = "when do i sleep best"
        #expect(!model.needsPlan)
        let first = Task { await model.ask() }
        await data.waitForPending(1)
        data.fail(at: 0, .subscriptionRequired)
        await first.value
        #expect(model.needsPlan)
        #expect(model.phase == .failed(.subscriptionRequired, previous: nil))
        #expect(model.query == "when do i sleep best", "their question stays in the field")
        // try again is not offered and does nothing: a plan is what changes the answer
        await model.retry()
        #expect(data.calls == 1)
        let again = Task { await model.askAgainAfterPlan() }
        await data.waitForPending(2)
        #expect(data.questions == ["when do i sleep best", "when do i sleep best"])
        data.fail(at: 1, .offline)
        await again.value
        #expect(!model.needsPlan)
        // with nothing refused, a confirmed plan asks nothing
        await model.askAgainAfterPlan()
        #expect(data.calls == 2)
    }

    @Test func clearCancelsAndDropsALateAnswer() async {
        let data = SteppedYou()
        let model = YouModel(data: data)
        model.query = "fixture question"
        let asking = Task { await model.ask() }
        await data.waitForPending(1)
        model.clear()
        data.reply(at: 0, SampleYou.sleepAnswer)
        await asking.value
        #expect(model.phase == .rest)
        #expect(model.answer == nil)
        #expect(data.cancelled == 1)
    }
}

extension YouModelTests {
    @Test func failedReaskKeepsThePreviousAnswerForRetry() async {
        let data = SteppedYou()
        var instant = ContinuousClock.now
        let model = YouModel(data: data, now: { instant })
        model.query = "first"
        let first = Task { await model.ask() }
        await data.waitForPending(1)
        data.reply(at: 0, SampleYou.sleepAnswer)
        await first.value
        instant += .milliseconds(600)
        model.query = "second"
        let second = Task { await model.ask() }
        await data.waitForPending(2)
        data.fail(at: 1, .server)
        await second.value
        #expect(model.phase == .failed(.server, previous: SampleYou.sleepAnswer))
        let retry = Task { await model.retry() }
        await data.waitForPending(3)
        #expect(model.phase == .asking(previous: SampleYou.sleepAnswer))
        data.reply(at: 2, SampleYou.nothingFound)
        await retry.value
        #expect(model.phase == .answered(SampleYou.nothingFound))
    }

    @Test func searchFailureWordsAndRetryRules() {
        #expect(Flows.Failure.offline.searchLine == "you're offline")
        #expect(Flows.Failure.server.searchLine == "retro couldn't reach your bank. try again.")
        #expect(Flows.Failure.spent(retryAfter: 3600).searchLine == "that's enough asking for today.")
        #expect(!Flows.Failure.spent(retryAfter: 3600).canRetrySearch)
        #expect(!Flows.Failure.tooLong.canRetrySearch)
    }

    @Test("an answer while the sheet closes is one call; a belief that cannot be confirmed shows no pills")
    func answerOnceAndPills() async {
        let data = SampleYou()
        let model = YouModel(data: data)
        await model.openNode(ref: SampleYou.priya.ref)
        async let first: Void = model.answer(.notRight)
        async let second: Void = model.answer(.notRight)
        _ = await (first, second)
        #expect(data.answerCount == 1)
        #expect(data.answered[SampleYou.priya.id] == .notRight)
        #expect(NodeSheet.showsPills(SampleYou.priya))
        let locked = Flows.Node(
            id: "x", ref: .init(kind: "fact", id: "x"), confirmed: false, canConfirm: false, kind: "k", name: "n", belief: "b", meta: "m",
            restsOn: [], linked: []
        )
        #expect(!NodeSheet.showsPills(locked))
    }

    /// A You seam whose answer waits for the test and then says the word wasn't kept.
    @MainActor
    private final class HeldAnswerYou: YouData {
        private var release: CheckedContinuation<Void, Never>?
        var waiting: Bool { release != nil }

        func atRest() async -> Flows.YouState<Flows.YouAtRest> { .loading }
        func ask(_: String) async -> Result<Flows.Answer, Flows.Failure> { .failure(.server) }
        func whatIKnow() async -> Flows.YouState<Flows.WhatIKnow> { .loading }
        func source(kind _: String, id _: String) async -> Flows.YouState<Flows.SourceEntry> { .failed(.gone) }

        func node(_ ref: Flows.NodeRef) async -> Flows.YouState<Flows.Node> {
            .content(Flows.Node(
                id: ref.id, ref: ref, confirmed: false, canConfirm: true, kind: "k", name: "n", belief: "b", meta: "m", restsOn: [], linked: []
            ))
        }

        func answer(_: Flows.NodeAnswer, node _: String) async -> Bool {
            await withCheckedContinuation { release = $0 }
            return false
        }

        func finish() {
            release?.resume()
            release = nil
        }
    }

    @Test("a word not kept reopens only its own sheet, never another node's the person opened and closed meanwhile")
    func refusedAnswerReopensOnlyItsOwnSheet() async throws {
        let data = HeldAnswerYou()
        let model = YouModel(data: data)
        await model.openNode(ref: .init(kind: "fact", id: "a"))
        let answering = Task { await model.answer(.stillTrue) }
        while !data.waiting {
            await Task.yield()
        }
        #expect(!model.sheetOpen)
        await model.openNode(ref: .init(kind: "fact", id: "b"))
        model.sheetOpen = false // the person closes b's sheet
        data.finish()
        await answering.value
        #expect(!model.sheetOpen, "a's refusal must not reopen b's sheet")

        // with nothing opened meanwhile, the refused word brings its own sheet back
        await model.openNode(ref: .init(kind: "fact", id: "c"))
        let again = Task { await model.answer(.stillTrue) }
        while !data.waiting {
            await Task.yield()
        }
        data.finish()
        await again.value
        #expect(model.sheetOpen)
    }

    @Test("a kept belief can still be called wrong, but still true is not sent again")
    func notRightOnAConfirmedBelief() async {
        let data = SampleYou()
        let model = YouModel(data: data)
        await model.openNode(ref: SampleYou.priya.ref)
        await model.answer(.stillTrue)
        await model.openNode(ref: SampleYou.priya.ref)
        #expect(model.node?.confirmed == true)
        await model.answer(.stillTrue)
        #expect(data.answerCount == 1, "still true is not sent twice")
        #expect(model.sheetOpen)
        await model.answer(.notRight)
        #expect(data.answerCount == 2)
        #expect(data.answered[SampleYou.priya.id] == .notRight)
    }

    @Test("the sample follows the live flow: a belief called wrong reopens on its own line")
    func sampleNotRightReopensSaid() async {
        let data = SampleYou()
        let model = YouModel(data: data)
        await model.openNode(ref: SampleYou.priya.ref)
        await model.answer(.notRight)
        await model.openNode(ref: SampleYou.priya.ref)
        #expect(model.node == nil)
        guard case let .failed(failure) = model.nodeState else {
            Issue.record("expected the said-not-right line, got \(model.nodeState)")
            return
        }
        #expect(failure.isSaidNotRight)
    }
}
