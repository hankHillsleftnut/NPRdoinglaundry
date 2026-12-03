import Foundation
import Observation
@testable import Retrospect
import Testing

/// A first-run seam that records every answer (key, words, how given) and answers as the test says.
@MainActor @Observable
private final class RecordingFirstRun: Flows.FirstRun {
    struct Sent: Equatable {
        let key: Flows.QuestionKey
        let text: String
        let given: Flows.FirstRunQuestion.Given
    }

    let questions: [Flows.FirstRunQuestion] = []
    private(set) var answeredKeys: Set<Flows.QuestionKey> = []
    private(set) var sent: [Sent] = []
    var outcome: Flows.AnswerOutcome = .saved

    func answer(_ key: Flows.QuestionKey, text: String, given: Flows.FirstRunQuestion.Given) async -> Flows.AnswerOutcome {
        sent.append(Sent(key: key, text: text, given: given))
        if outcome == .saved {
            answeredKeys.insert(key)
        }
        return outcome
    }

    func finishQuestions() async {}
}

/// A first-run seam whose answers wait until the test lets each one go, in any order.
@MainActor @Observable
private final class SuspendingFirstRun: Flows.FirstRun {
    let questions: [Flows.FirstRunQuestion] = []
    let answeredKeys: Set<Flows.QuestionKey> = []
    @ObservationIgnored private var waiting: [CheckedContinuation<Flows.AnswerOutcome, Never>] = []

    var pending: Int {
        waiting.count
    }

    func answer(_: Flows.QuestionKey, text _: String, given _: Flows.FirstRunQuestion.Given) async -> Flows.AnswerOutcome {
        await withCheckedContinuation { waiting.append($0) }
    }

    /// Lets the `index`-th answer still waiting finish with `outcome`.
    func finish(_ index: Int, with outcome: Flows.AnswerOutcome) {
        waiting.remove(at: index).resume(returning: outcome)
    }

    func finishQuestions() async {}
}

/// A first episode that stays where the test puts it, and counts every refresh.
@MainActor @Observable
private final class HeldEpisode: Flows.FirstEpisode {
    var state: Flows.FirstEpisodeState
    private(set) var refreshes = 0

    init(_ state: Flows.FirstEpisodeState) {
        self.state = state
    }

    func refresh() async {
        refreshes += 1
    }
}

/// Listening the test drives by hand; counts listens and stops.
@MainActor
private final class HeldListening: Flows.Listening {
    private(set) var listens = 0
    private(set) var stops = 0
    private var continuation: AsyncStream<Flows.Heard>.Continuation?

    func listen() -> AsyncStream<Flows.Heard> {
        listens += 1
        let (stream, continuation) = AsyncStream<Flows.Heard>.makeStream()
        self.continuation = continuation
        return stream
    }

    func stop() {
        stops += 1
        continuation?.finish()
        continuation = nil
    }

    func finish() {
        continuation?.yield(.ended)
        continuation?.finish()
        continuation = nil
    }
}

/// A clock whose sleeps end at once (the sample listening, without waiting).
private struct ImmediateClock: Clock {
    typealias Instant = ContinuousClock.Instant

    var now: Instant {
        ContinuousClock.now
    }

    var minimumResolution: Duration {
        .zero
    }

    func sleep(until _: Instant, tolerance _: Duration?) async throws {}
}

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct GettingReadyModelTests {
    private let clock = TestClock()
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    @MainActor
    private final class Calls {
        var answered: [String] = []
        var ready = 0
    }

    private let calls = Calls()

    private func make(
        episode: any Flows.FirstEpisode,
        firstRun: RecordingFirstRun? = nil,
        listening: HeldListening? = nil,
        kept: String? = nil,
        secondsIn: TimeInterval = 66
    ) -> GettingReadyModel {
        let now = start.addingTimeInterval(secondsIn)
        let model = GettingReadyModel(
            firstRun: firstRun ?? RecordingFirstRun(),
            episode: episode,
            dreaming: NoDreaming(),
            listening: listening ?? HeldListening(),
            kept: kept,
            clock: clock,
            now: { now }
        )
        let calls = calls
        model.onAnswered = { _, words in calls.answered.append(words) }
        model.onReady = { calls.ready += 1 }
        return model
    }

    private var waiting: HeldEpisode {
        HeldEpisode(.waiting(since: start))
    }

    /// Lets the main actor run queued work until `condition` holds (bounded).
    private func settle(_ condition: () -> Bool) async {
        for _ in 0 ..< 400 where !condition() {
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(1))
        }
    }

    /// Moves the clock by `seconds`, waiting for the watch to be asleep first and to act after.
    private func tick(_ seconds: Int, then condition: () -> Bool = { true }) async {
        await settle { clock.pendingSleeps >= 1 }
        clock.advance(by: .seconds(seconds))
        await settle(condition)
    }

    // MARK: Words arriving

    @Test("words arrive in order; only the newest is still pending; the chip carries them as they go in")
    func wordsArrive() async {
        let model = make(episode: waiting)
        await model.heard(.partial(["the"]))
        #expect(model.words.map(\.text) == ["the"])
        #expect(model.words.map(\.isPending) == [true])
        await model.heard(.partial(["the", "investor", "call", "on", "thursday"]))
        #expect(model.words.map(\.isPending) == [false, false, false, false, true])
        #expect(model.summary == nil, "no summary source: the literal words never show in the bubble")
        #expect(model.spokenWords == "the investor call on thursday")
    }

    @Test("the end of an utterance sends this.week, given by voice, once; a second end sends nothing")
    func utteranceGoesInOnce() async {
        let firstRun = RecordingFirstRun()
        let model = make(episode: waiting, firstRun: firstRun)
        await model.heard(.partial(["the", "investor", "call"]))
        await model.heard(.ended)
        await model.heard(.ended)
        #expect(firstRun.sent == [.init(key: .thisWeek, text: "the investor call", given: .voice)])
        #expect(calls.answered == ["the investor call"])
        #expect(model.words.allSatisfy { !$0.isPending })
        #expect(model.summary == nil, "no summary source: the literal words never show in the bubble")
    }

    @Test("a timeout preserves a spoken answer without sending")
    func quietNeverSends() async {
        let firstRun = RecordingFirstRun()
        let model = make(episode: waiting, firstRun: firstRun)
        await model.heard(.partial(["the", "call"]))
        #expect(firstRun.sent.isEmpty)
        await model.heard(.timedOut(["the", "call"]))
        #expect(model.composerMode == .muted)
        #expect(model.draft == "the call")
        #expect(firstRun.sent.isEmpty)
    }

    @Test("after timeout the mic appends to the carried words and Done sends")
    func resumeAfterTimeout() async {
        let firstRun = RecordingFirstRun()
        let listening = HeldListening()
        let model = make(episode: waiting, firstRun: firstRun, listening: listening)
        let run = Task { await model.run() }
        await settle { listening.listens == 1 }
        await model.heard(.partial(["the", "call"]))
        await model.heard(.timedOut(["the", "call"]))
        model.setComposerMode(.listening)
        await model.heard(.partial(["tomorrow"]))
        #expect(model.spokenWords == "the call tomorrow")
        #expect(firstRun.sent.isEmpty)
        model.finishListening()
        await settle { !firstRun.sent.isEmpty }
        #expect(firstRun.sent.first?.text == "the call tomorrow")
        #expect(firstRun.sent.first?.given == .voice)
        model.pageLeft()
        run.cancel()
        await run.value
    }

    @Test("editing a timed-out answer changes its origin to typed")
    func editedTimeoutIsTyped() async {
        let firstRun = RecordingFirstRun()
        let listening = HeldListening()
        let model = make(episode: waiting, firstRun: firstRun, listening: listening)
        let run = Task { await model.run() }
        await settle { listening.listens == 1 }
        await model.heard(.partial(["the", "call"]))
        await model.heard(.timedOut(["the", "call"]))
        model.draft += " edited"
        model.setComposerMode(.listening)
        model.finishListening()
        await settle { !firstRun.sent.isEmpty }
        #expect(firstRun.sent.first?.text == "the call edited")
        #expect(firstRun.sent.first?.given == .typed)
        model.pageLeft()
        run.cancel()
        await run.value
    }

    @Test("a word that changes arrives again: a new identity, so it blurs in")
    func changedWordIsNew() async {
        let model = make(episode: waiting)
        await model.heard(.partial(["the", "thurs"]))
        let before = model.words.map(\.id)
        await model.heard(.partial(["the", "thursday"]))
        #expect(model.words[0].id == before[0])
        #expect(model.words[1].id != before[1])
    }

    // MARK: Typing

    @Test("a typed send goes in, given typed, trimmed; it shows under the question and on the chip")
    func typedGoesIn() async {
        let firstRun = RecordingFirstRun()
        let model = make(episode: waiting, firstRun: firstRun)
        model.setComposerMode(.muted)
        model.draft = "  the call  "
        await model.sendTyped(model.draft)
        #expect(firstRun.sent == [.init(key: .thisWeek, text: "the call", given: .typed)])
        #expect(model.draft.isEmpty)
        #expect(model.spokenWords == "the call")
        #expect(model.summary == nil, "no summary source: the literal words never show in the bubble")
    }

    @Test("empty words are never sent")
    func emptyNeverSent() async {
        let firstRun = RecordingFirstRun()
        let model = make(episode: waiting, firstRun: firstRun)
        await model.sendTyped("   ")
        await model.heard(.partial([]))
        await model.heard(.ended)
        #expect(firstRun.sent.isEmpty)
        #expect(calls.answered.isEmpty)
    }

    @Test("an answer that isn't kept keeps the words in the field, says so once, and the chip goes back")
    func failureKeepsTheWords() async {
        let firstRun = RecordingFirstRun()
        let model = make(episode: waiting, firstRun: firstRun, kept: "the board meeting")
        firstRun.outcome = .failedKept(.network)
        await model.heard(.partial(["the", "investor", "call"]))
        await model.heard(.ended)
        #expect(model.failures == 1)
        #expect(model.isFailing)
        #expect(model.failureLine == QuestionsModel.offlineLine)
        #expect(model.draft == "the investor call")
        #expect(model.composerMode == .muted)
        #expect(model.summary == nil, "no summary source: the literal words never show in the bubble")
        #expect(calls.answered.isEmpty)

        firstRun.outcome = .saved
        await model.sendTyped(model.draft)
        #expect(!model.isFailing)
        #expect(model.summary == nil, "no summary source: the literal words never show in the bubble")
    }

    @Test("DS-001: an answer that isn't kept for another reason is not called offline")
    func aFailedSaveIsNotCalledOffline() async {
        let firstRun = RecordingFirstRun()
        let model = make(episode: waiting, firstRun: firstRun)
        firstRun.outcome = .failedKept(.unknown)
        await model.sendTyped("the investor call")
        #expect(model.isFailing)
        #expect(model.failureLine == QuestionsModel.refusedLine)
        firstRun.outcome = .saved
        await model.sendTyped(model.draft)
        #expect(model.failureLine == nil)
    }

    @Test("switching to typing mid-sentence stops listening and moves the unsent words into the field")
    func muteMidSentence() async {
        let firstRun = RecordingFirstRun()
        let listening = HeldListening()
        let model = make(episode: waiting, firstRun: firstRun, listening: listening)
        await model.heard(.partial(["the", "investor"]))
        model.setComposerMode(.muted)
        #expect(listening.stops >= 1)
        #expect(model.draft == "the investor")
        #expect(model.summary == nil)
        // the words moved into the field: none stay on the page, soft or otherwise
        #expect(model.words.isEmpty)
        #expect(firstRun.sent.isEmpty)
        // a late end of that utterance sends nothing: its words are in the field
        await model.heard(.ended)
        #expect(firstRun.sent.isEmpty)
    }

    @Test("muting mid-sentence with an answer already kept shows that answer again, whole")
    func muteShowsKept() async {
        let model = make(episode: waiting, kept: "the board meeting")
        await model.heard(.partial(["the", "investor"]))
        model.setComposerMode(.muted)
        #expect(model.spokenWords == "the board meeting")
        #expect(model.words.allSatisfy { !$0.isPending })
        #expect(model.draft == "the investor")
    }

    @Test("episode readiness keeps the page editable until Done saves every word")
    func madeMidSentence() async {
        let firstRun = RecordingFirstRun()
        let episode = waiting
        let model = make(episode: episode, firstRun: firstRun)
        var sentWhenTold: [RecordingFirstRun.Sent] = []
        model.onReady = { sentWhenTold = firstRun.sent }
        await model.heard(.partial(["pottery"]))
        episode.state = SampleFirstEpisode.readyState
        await model.run()
        #expect(firstRun.sent.isEmpty)
        #expect(calls.ready == 0)
        #expect(sentWhenTold.isEmpty)
        #expect(model.composerMode == .listening)
        await model.heard(.partial(["pottery", "tomorrow"]))
        await model.heard(.ended)
        #expect(firstRun.sent.first?.text == "pottery tomorrow")
        #expect(sentWhenTold == firstRun.sent)
        #expect(model.phase == .ready)
        model.pageLeft()
    }

    @Test("clearing the draft on the ready page moves on")
    func clearedDraftOnReadyHandsOff() async {
        let episode = waiting
        let model = make(episode: episode, firstRun: RecordingFirstRun())
        await model.heard(.partial(["pottery"]))
        await model.heard(.timedOut(["pottery"]))
        episode.state = SampleFirstEpisode.readyState
        await model.run()
        #expect(calls.ready == 0)
        model.draft = ""
        model.draftChanged()
        #expect(calls.ready == 1)
    }

    @Test("a timed-out draft prevents the ready handoff; failed saves keep it editable")
    func readyWaitsForDraft() async {
        let firstRun = RecordingFirstRun()
        let episode = waiting
        let model = make(episode: episode, firstRun: firstRun)
        await model.heard(.partial(["pottery"]))
        await model.heard(.timedOut(["pottery"]))
        episode.state = SampleFirstEpisode.readyState
        await model.run()
        #expect(calls.ready == 0)
        #expect(model.draft == "pottery")
        firstRun.outcome = .failedKept(.network)
        await model.sendTyped(model.draft)
        #expect(calls.ready == 0)
        #expect(model.draft == "pottery")
        firstRun.outcome = .saved
        await model.sendTyped(model.draft)
        #expect(calls.ready == 1)
        model.pageLeft()
    }

    @Test("ready never replaces the page while an answer is still saving")
    func readyWaitsForSave() async {
        let firstRun = SuspendingFirstRun()
        let episode = waiting
        let model = GettingReadyModel(firstRun: firstRun, episode: episode, dreaming: NoDreaming(), listening: HeldListening(), clock: clock, now: { start })
        var ready = 0
        model.onReady = { ready += 1 }
        await model.heard(.partial(["pottery"]))
        let saving = Task { await model.heard(.ended) }
        await settle { firstRun.pending == 1 }
        episode.state = SampleFirstEpisode.readyState
        await model.run()
        #expect(ready == 0)
        firstRun.finish(0, with: .saved)
        await saving.value
        #expect(ready == 1)
        model.pageLeft()
    }

    @Test("an older save never mutes a new listening session, even if it fails")
    func saveDoesNotStopNewListening() async {
        let outcomes: [Flows.AnswerOutcome] = [.saved, .failedKept(.network)]
        for outcome in outcomes {
            let firstRun = SuspendingFirstRun()
            let listening = HeldListening()
            let model = GettingReadyModel(firstRun: firstRun, episode: waiting, dreaming: NoDreaming(), listening: listening, clock: clock, now: { start })
            let run = Task { await model.run() }
            await settle { listening.listens == 1 }
            await model.heard(.partial(["first"]))
            let saving = Task { await model.heard(.ended) }
            await settle { firstRun.pending == 1 }
            #expect(model.composerMode == .muted)
            model.setComposerMode(.listening)
            await model.heard(.partial(["second"]))
            let stops = listening.stops
            firstRun.finish(0, with: outcome)
            await saving.value
            #expect(model.composerMode == .listening)
            #expect(model.spokenWords == "second")
            #expect(listening.stops == stops)
            model.pageLeft()
            run.cancel()
            await run.value
        }
    }

    @Test("sends that finish out of order: only the newest decides the chip, the kept answer and the field")
    func newestSendWins() async {
        let firstRun = SuspendingFirstRun()
        let model = GettingReadyModel(firstRun: firstRun, episode: waiting, dreaming: NoDreaming(), listening: HeldListening(), clock: clock, now: { start })
        var answered: [String] = []
        model.onAnswered = { _, words in answered.append(words) }
        await model.heard(.partial(["the", "investor", "call"]))
        let voice = Task { await model.heard(.ended) }
        await settle { firstRun.pending == 1 }
        let typed = Task { await model.sendTyped("the board meeting") }
        await settle { firstRun.pending == 2 }
        // the typed answer lands first; the older voice answer comes back later
        firstRun.finish(1, with: .saved)
        await typed.value
        firstRun.finish(0, with: .failedKept(.network))
        await voice.value
        #expect(model.summary == nil, "no summary source: the literal words never show in the bubble")
        #expect(answered == ["the board meeting"])
        #expect(model.draft.isEmpty)
        #expect(!model.isFailing)
    }

    @Test("on screen it listens; back to talking after typing listens again; off screen it stops")
    func listensWhileOnScreen() async {
        let listening = HeldListening()
        let model = make(episode: waiting, listening: listening)
        let page = Task { await model.run() }
        await settle { listening.listens == 1 }
        #expect(listening.listens == 1)
        model.setComposerMode(.muted)
        model.setComposerMode(.listening)
        #expect(listening.listens == 2)
        model.pageLeft()
        page.cancel()
        model.setComposerMode(.muted)
        model.setComposerMode(.listening)
        #expect(listening.listens == 2)
    }

    @Test("covered by the tease the page stays mounted but stops listening and keeps its words; uncovered it listens again")
    func coveredPageStopsListening() async {
        let listening = HeldListening()
        let model = make(episode: waiting, listening: listening)
        let page = Task { await model.run() }
        await settle { listening.listens == 1 }
        await model.heard(.partial(["pottery"]))
        model.setListeningPaused(true)
        #expect(listening.stops >= 1, "the mic is off while the tease plays")
        #expect(model.spokenWords == "pottery", "the words are kept")
        // the composer's corner cannot bring the ear back under the player
        model.setComposerMode(.muted)
        model.setComposerMode(.listening)
        #expect(listening.listens == 1)
        model.setListeningPaused(false)
        #expect(listening.listens == 2)
        model.pageLeft()
        page.cancel()
    }

    // MARK: The line and the watch

    @Test("the line follows the wait against ~2 min: 55% at 66 s, never full while making")
    func lineFollowsTheWait() {
        #expect(GettingReadyModel.progress(since: start, now: start) == 0)
        #expect(abs(GettingReadyModel.progress(since: start, now: start.addingTimeInterval(66)) - 0.55) < 0.0001)
        #expect(GettingReadyModel.progress(since: start, now: start.addingTimeInterval(600)) == GettingReadyModel.makingCap)
        #expect(GettingReadyModel.progress(since: start, now: start.addingTimeInterval(-5)) == 0)
        #expect(GettingReadyModel.makingCap < 1)
    }

    @Test("the first frame draws the line where the wait is; nothing is handed off before run()")
    func firstFrame() {
        let model = make(episode: waiting)
        #expect(abs(model.episodeProgress - 0.55) < 0.0001)
        #expect(model.phase == .making)
        let made = make(episode: HeldEpisode(SampleFirstEpisode.readyState))
        #expect(made.episodeProgress == 1)
        #expect(made.phase == .making)
        #expect(calls.ready == 0)
    }

    @Test("on screen and making, it asks every 10 seconds; made fills the line and tells the host once")
    func watchesUntilMade() async {
        let episode = waiting
        let model = make(episode: episode)
        let page = Task { await model.run() }
        await tick(9) { clock.pendingSleeps >= 1 }
        #expect(episode.refreshes == 0)
        await tick(1) { episode.refreshes == 1 }
        #expect(episode.refreshes == 1)
        #expect(model.phase == .making)
        episode.state = SampleFirstEpisode.readyState
        await tick(10) { model.phase == .ready }
        #expect(model.phase == .ready)
        #expect(model.episodeProgress == 1)
        #expect(calls.ready == 1)
        await page.value
        #expect(clock.pendingSleeps == 0)
        // a second run of a made page never tells the host again
        await model.run()
        #expect(calls.ready == 1)
        model.pageLeft()
    }

    @Test("made without its audio still hands off (the host decides what opens)")
    func unavailableHandsOff() async {
        let model = make(episode: HeldEpisode(.unavailable(title: "x")))
        await model.run()
        #expect(model.phase == .ready)
        #expect(calls.ready == 1)
        model.pageLeft()
    }

    @Test("leaving the page stops the asking: the clock moves on and nothing more is asked")
    func stopsOffScreen() async {
        let episode = waiting
        let model = make(episode: episode)
        let page = Task { await model.run() }
        await tick(10) { episode.refreshes == 1 }
        page.cancel()
        model.pageLeft()
        await settle { clock.heldSleeps == 0 }
        clock.advance(by: .seconds(60))
        await settle { false }
        #expect(episode.refreshes == 1)
        #expect(model.phase == .making)
    }

    // MARK: Resume, words, the card

    @Test("a kept answer comes back: shown whole under the question and on the chip")
    func resumeShowsKept() {
        let model = make(episode: waiting, kept: "the investor call on thursday")
        #expect(model.summary == nil, "no summary source: the literal words never show in the bubble")
        #expect(model.words.map(\.text) == ["the", "investor", "call", "on", "thursday"])
        #expect(model.words.allSatisfy { !$0.isPending })
    }

    @Test("Paper's words, verbatim")
    func copy() {
        #expect(GettingReadyModel.question == "while i get your first episode ready: what's one thing you want this week to go well?")
        #expect(GettingReadyModel.cardTitle == "your first episode")
        #expect(GettingReadyModel.cardLine == "weaving in what you just said · ~2 min")
        #expect(GettingReadyModel.keepTalking == "keep talking; it all goes in.")
        #expect(GettingReadyModel.progress == FlowProgress(from: 0.55, to: 0.92))
    }

    @Test("the making row has no play, and VoiceOver hears it in words")
    func makingRow() {
        let state = RBriefCard.State.firstEpisodeMaking(line: GettingReadyModel.cardLine, progress: 0.55)
        #expect(!RBriefCard.hasPlay(state))
        #expect(
            RBriefCard.spoken(length: nil, headline: "your first episode", state: state)
                == "your first episode, being made, weaving in what you just said, about 2 minutes"
        )
    }

    // MARK: The sample listening

    @Test("the sample hears Paper's answer word by word, then ends; a second listen hears nothing more")
    func sampleListening() async {
        let listening = SampleListening(clock: ImmediateClock())
        var events: [Flows.Heard] = []
        for await event in listening.listen() {
            events.append(event)
        }
        #expect(events.count == SampleListening.utterance.count + 1)
        #expect(events.last == .ended)
        #expect(events[events.count - 2] == .partial(SampleListening.utterance))
        let again = listening.listen()
        listening.stop()
        var more = 0
        for await _ in again {
            more += 1
        }
        #expect(more == 0)
    }

    @Test("Paper's still: the whole answer at once, the last word pending, and it never ends")
    func sampleStill() async {
        let listening = SampleListening(clock: ImmediateClock(), ends: false, waits: false)
        let stream = listening.listen()
        var iterator = stream.makeAsyncIterator()
        let first = await iterator.next()
        #expect(first == .partial(SampleListening.utterance))
        listening.stop()
        let after = await iterator.next()
        #expect(after == nil)
    }

    // MARK: Slow, quiet and the way out (FR.b4.ready)

    private func makeLeaving(
        episode: any Flows.FirstEpisode,
        firstRun: RecordingFirstRun? = nil,
        listening: HeldListening? = nil,
        leaves: LeaveCount
    ) -> GettingReadyModel {
        let now = start.addingTimeInterval(GettingReadyModel.slowAfter)
        let model = GettingReadyModel(
            firstRun: firstRun ?? RecordingFirstRun(), episode: episode, dreaming: NoDreaming(), listening: listening, clock: clock, now: { now }
        )
        let calls = calls
        model.onReady = { calls.ready += 1 }
        model.onLeave = { leaves.count += 1 }
        return model
    }

    @MainActor
    private final class LeaveCount {
        var count = 0
    }

    @Test("15 minutes of waiting turns the page slow; the pill leaves once")
    func slowThenLeave() {
        let leaves = LeaveCount()
        let model = makeLeaving(episode: waiting, listening: HeldListening(), leaves: leaves)
        #expect(model.phase == .slow)
        #expect(model.canLeave)
        model.leaveTapped()
        model.leaveTapped()
        #expect(leaves.count == 1)
        #expect(calls.ready == 0)
    }

    @Test("the wait is not slow before 15 minutes, and there is no pill then")
    func notSlowYet() {
        let model = make(episode: waiting, secondsIn: GettingReadyModel.slowAfter - 1)
        #expect(model.phase == .making)
        #expect(!model.canLeave)
        var leaves = 0
        model.onLeave = { leaves += 1 }
        model.leaveTapped()
        #expect(leaves == 0)
    }

    @Test("a seam answering quiet gives the quiet look with the server's line, stops asking, and never calls ready")
    func quietLook() async {
        let episode = waiting
        let early = make(episode: episode)
        let page = Task { await early.run() }
        episode.state = .quiet(line: "a quiet week.")
        await tick(10) { early.phase != .making }
        #expect(early.phase == .quiet(line: "a quiet week."))
        #expect(early.cardLine == "a quiet week.")
        #expect(early.episodeProgress == 0)
        let asked = episode.refreshes
        clock.advance(by: .seconds(60))
        await settle { false }
        #expect(episode.refreshes == asked)
        #expect(calls.ready == 0)
        page.cancel()
        var leaves = 0
        early.onLeave = { leaves += 1 }
        early.leaveTapped()
        #expect(leaves == 1)
    }

    @Test("without an ear the page is typed: muted on arrival, listening is a no-op, and answers still go in, also slow and quiet")
    func typedPage() async {
        let firstRun = RecordingFirstRun()
        let leaves = LeaveCount()
        let model = makeLeaving(episode: waiting, firstRun: firstRun, listening: nil, leaves: leaves)
        #expect(model.composerMode == .muted)
        #expect(!model.hasEar)
        let page = Task { await model.run() }
        model.setComposerMode(.listening)
        model.setComposerMode(.muted)
        await model.sendTyped("the investor call")
        #expect(model.phase == .slow)
        #expect(firstRun.sent.map(\.key) == [.thisWeek])
        #expect(firstRun.sent.map(\.given) == [.typed])
        page.cancel()
    }

    @Test("a quiet page still keeps typed answers")
    func quietKeepsAnswers() async {
        let firstRun = RecordingFirstRun()
        let model = GettingReadyModel(
            firstRun: firstRun, episode: HeldEpisode(.quiet(line: "a quiet week.")), dreaming: NoDreaming(), listening: nil, clock: clock, now: { start }
        )
        #expect(model.phase == .quiet(line: "a quiet week."))
        await model.sendTyped("a slow week")
        #expect(firstRun.sent.count == 1)
        #expect(firstRun.sent.first?.given == .typed)
    }

    @Test("ready after slow hands off once: onReady once, onLeave never")
    func readyAfterSlow() async {
        let episode = waiting
        let leaves = LeaveCount()
        let model = makeLeaving(episode: episode, listening: HeldListening(), leaves: leaves)
        #expect(model.phase == .slow)
        let page = Task { await model.run() }
        episode.state = SampleFirstEpisode.readyState
        await tick(10) { model.phase == .ready }
        #expect(model.phase == .ready)
        #expect(calls.ready == 1)
        model.leaveTapped()
        #expect(leaves.count == 0)
        #expect(!model.canLeave)
        page.cancel()
    }

    @Test("leaving first keeps ready from firing afterwards")
    func leaveThenReady() async {
        let episode = waiting
        let leaves = LeaveCount()
        let model = makeLeaving(episode: episode, listening: HeldListening(), leaves: leaves)
        model.leaveTapped()
        let page = Task { await model.run() }
        episode.state = SampleFirstEpisode.readyState
        await tick(10) { episode.refreshes >= 1 }
        #expect(leaves.count == 1)
        #expect(calls.ready == 0)
        page.cancel()
    }
}

// MARK: - Change 48 (F243 E1, F260): the thinking-aloud lines. The page shows only lines the read gave it.

@MainActor
@Observable
private final class ScriptedDreaming: Flows.Dreaming {
    var state = Flows.DreamingState()
    var asks = 0
    func refresh() async {
        asks += 1
    }
}

@MainActor
struct DreamingTests {
    private func line(_ id: String) -> Flows.DreamLine {
        Flows.DreamLine(id: id, text: "line \(id)")
    }

    private func answer(_ lines: [(String, String)], sources: [String] = ["calendar"], reading: Bool = true) -> Backend.Endpoints.OnboardingDreaming.Dreaming {
        .init(lines: lines.map { .init(id: $0.0, text: $0.1) }, sources: sources, reading: reading)
    }

    @Test("the next line: in order, round again after the last; none when there are none")
    func nextThought() {
        let lines = [line("a"), line("b"), line("c")]
        #expect(GettingReadyModel.nextThought(after: nil, in: []) == nil)
        #expect(GettingReadyModel.nextThought(after: "a", in: []) == nil)
        #expect(GettingReadyModel.nextThought(after: nil, in: lines) == lines[0])
        #expect(GettingReadyModel.nextThought(after: "a", in: lines) == lines[1])
        #expect(GettingReadyModel.nextThought(after: "c", in: lines) == lines[0])
        #expect(GettingReadyModel.nextThought(after: "gone", in: lines) == lines[0])
        #expect(GettingReadyModel.nextThought(after: "a", in: [line("a")]) == line("a"))
    }

    @Test("the page shows no line until the read gives one, then the read's lines one at a time")
    func pageShowsOnlyReadLines() {
        let dreaming = ScriptedDreaming()
        let model = GettingReadyModel(
            firstRun: RecordingFirstRun(), episode: HeldEpisode(.waiting(since: Date())), dreaming: dreaming, listening: nil
        )
        model.showNextThought()
        #expect(model.thought == nil)
        dreaming.state.lines = [line("a"), line("b")]
        model.showNextThought()
        #expect(model.thought == line("a"))
        model.showNextThought()
        #expect(model.thought == line("b"))
        model.showNextThought()
        #expect(model.thought == line("a"))
    }

    @Test("a quiet week shows the server's own line, not a read line")
    func quietWeek() {
        let dreaming = ScriptedDreaming()
        dreaming.state.lines = [line("a")]
        let model = GettingReadyModel(
            firstRun: RecordingFirstRun(), episode: HeldEpisode(.quiet(line: "a quiet week.")), dreaming: dreaming, listening: nil
        )
        model.showNextThought()
        #expect(model.thought?.text == "a quiet week.")
    }

    // MARK: F370 (founder: "I don't see any text for the dreaming part right now"): the page's own line is always there

    @Test("F370: the calm line is there from the first frame, before anything is asked, in the founder's lowercase voice")
    func waitLineAtOnce() {
        let model = GettingReadyModel(
            firstRun: RecordingFirstRun(), episode: HeldEpisode(.waiting(since: Date())), dreaming: NoDreaming(), listening: nil
        )
        #expect(model.waitLine == "this takes a few minutes. feel free to close the app, we'll ping you when it's ready.")
        #expect(GettingReadyModel.waitLine == GettingReadyModel.waitLine.lowercased())
        #expect(GettingReadyModel.arrival.contains(GettingReadyModel.waitLine))
    }

    @Test("F370: no lines ever come (the read answers empty): the calm line stays, and no read line is made up")
    func waitLineWithNoLines() async {
        let dreaming = LiveDreaming(fetch: { .init(lines: [], sources: [], reading: true) })
        let model = GettingReadyModel(
            firstRun: RecordingFirstRun(), episode: HeldEpisode(.waiting(since: Date())), dreaming: dreaming, listening: nil
        )
        for _ in 0 ..< 3 {
            await dreaming.refresh()
            model.showNextThought()
            #expect(model.waitLine == GettingReadyModel.waitLine)
            #expect(model.thought == nil)
        }
    }

    @Test("F370: the ask fails (the brain's route answered 404 on his phone): the calm line stays through the page's own loop")
    func waitLineWhenTheAskFails() async {
        // a 404 reaches the seam as a thrown send, which `LiveDreaming(client:)` turns into no answer
        var asks = 0
        let dreaming = LiveDreaming(fetch: {
            asks += 1
            return nil
        })
        let clock = TestClock()
        let model = GettingReadyModel(
            firstRun: RecordingFirstRun(), episode: HeldEpisode(.waiting(since: Date())), dreaming: dreaming, listening: nil, clock: clock
        )
        let task = Task { await model.dream() }
        for _ in 0 ..< 4 {
            for _ in 0 ..< 50 {
                await Task.yield()
            }
            #expect(model.waitLine == GettingReadyModel.waitLine)
            #expect(model.thought == nil)
            clock.advance(by: GettingReadyModel.lineHold)
        }
        #expect(asks >= 1)
        #expect(!dreaming.state.hasAnswered)
        task.cancel()
    }

    @Test("F370: read lines arriving take their own place; the calm line is not removed or replaced by them")
    func waitLineBesideReadLines() {
        let dreaming = ScriptedDreaming()
        let model = GettingReadyModel(
            firstRun: RecordingFirstRun(), episode: HeldEpisode(.waiting(since: Date())), dreaming: dreaming, listening: nil
        )
        model.showNextThought()
        #expect(model.thought == nil)
        #expect(model.waitLine == GettingReadyModel.waitLine)
        dreaming.state.lines = [line("a"), line("b")]
        for expected in ["a", "b", "a"] {
            model.showNextThought()
            #expect(model.thought == line(expected))
            #expect(model.waitLine == GettingReadyModel.waitLine)
        }
    }

    @Test("F370: a quiet week has no episode to ping about, so only the server's own line shows")
    func waitLineQuietWeek() {
        let model = GettingReadyModel(
            firstRun: RecordingFirstRun(), episode: HeldEpisode(.quiet(line: "a quiet week.")), dreaming: NoDreaming(), listening: nil
        )
        model.showNextThought()
        #expect(model.waitLine == nil)
        #expect(model.thought?.text == "a quiet week.")
    }

    @Test("F263 + pick A: a slow read (or a read with no sources) shows no line at all, only the dot and the field")
    func slowReadShowsNoLine() {
        let dreaming = ScriptedDreaming()
        dreaming.state = Flows.DreamingState(lines: [], hasSources: false, reading: false, hasAnswered: true)
        let model = GettingReadyModel(
            firstRun: RecordingFirstRun(), episode: HeldEpisode(.waiting(since: Date())), dreaming: dreaming, listening: nil
        )
        for _ in 0 ..< 3 {
            model.showNextThought()
            #expect(model.thought == nil)
        }
        dreaming.state.reading = true
        model.showNextThought()
        #expect(model.thought == nil)
        #expect(GettingReadyScenario.allCases.map(\.rawValue) == ["getting-ready", "getting-ready-still", "getting-ready-slow-read"])
        #expect(GettingReadyScenario.slowRead.dreamLines.isEmpty)
    }

    @Test("review L1: the page asks for lines on arrival and then every 10 s, never more often")
    func asksEveryTenSeconds() async {
        let dreaming = ScriptedDreaming()
        dreaming.state.reading = true
        let clock = TestClock()
        let model = GettingReadyModel(
            firstRun: RecordingFirstRun(), episode: HeldEpisode(.waiting(since: Date())), dreaming: dreaming, listening: nil, clock: clock
        )
        #expect(GettingReadyModel.dreamAskEvery == .seconds(10))
        let task = Task { await model.dream() }
        for _ in 0 ..< 50 {
            await Task.yield()
        }
        #expect(dreaming.asks == 1)
        // three holds (9.6 s): no new ask; the fourth (12.8 s) asks once
        for expected in [1, 1, 1, 2] {
            clock.advance(by: GettingReadyModel.lineHold)
            for _ in 0 ..< 50 {
                await Task.yield()
            }
            #expect(dreaming.asks == expected)
        }
        task.cancel()
    }

    @Test("no dreaming seam: never a line")
    func noDreaming() async {
        let model = GettingReadyModel(firstRun: RecordingFirstRun(), episode: HeldEpisode(.waiting(since: Date())), dreaming: NoDreaming(), listening: nil)
        model.showNextThought()
        #expect(model.thought == nil)
        let none = NoDreaming()
        await none.refresh()
        #expect(none.state.lines.isEmpty)
    }

    @Test("the live seam: new lines join at the end, shown lines keep their place, repeats and blanks are dropped")
    func merged() {
        var state = LiveDreaming.merged(Flows.DreamingState(), with: answer([("1", "reading your calendar…"), ("2", " ")]))
        #expect(state.lines.map(\.id) == ["1"])
        #expect(state.hasSources && state.reading && state.hasAnswered)
        state = LiveDreaming.merged(state, with: answer([("3", "most of it happens before noon."), ("1", "changed")], reading: false))
        #expect(state.lines.map(\.id) == ["1", "3"])
        #expect(state.lines[0].text == "reading your calendar…")
        #expect(!state.reading)
        // a restarted brain answers empty for a while: what was shown stays
        state = LiveDreaming.merged(state, with: answer([], sources: []))
        #expect(state.lines.map(\.id) == ["1", "3"])
        #expect(state.hasSources)
    }

    @Test("the live seam keeps what it had when an ask fails, and asks nothing once stopped")
    func liveFailsSoft() async {
        var replies: [Backend.Endpoints.OnboardingDreaming.Dreaming?] = [answer([("1", "reading your mail…")]), nil]
        var asks = 0
        let live = LiveDreaming(fetch: {
            asks += 1
            return replies.isEmpty ? nil : replies.removeFirst()
        })
        await live.refresh()
        await live.refresh()
        #expect(live.state.lines.map(\.id) == ["1"])
        live.stop()
        await live.refresh()
        #expect(asks == 2)
    }

    @Test("the description names counts only, never a line")
    func description() {
        var state = Flows.DreamingState()
        state.lines = [Flows.DreamLine(id: "1", text: "tuesday is the fullest day.")]
        #expect(!String(describing: state).contains("tuesday"))
        #expect(!String(reflecting: state).contains("tuesday"))
    }

    @Test("the endpoint: an authenticated GET of /v2/onboarding/dreaming that decodes lines, sources and reading")
    func endpoint() throws {
        let endpoint = Backend.Endpoints.OnboardingDreaming()
        #expect(endpoint.method == .get)
        #expect(endpoint.path == .onboardingDreaming && endpoint.path.rawValue == "/v2/onboarding/dreaming")
        #expect(endpoint.requiresAuth)
        let json = #"{"lines":[{"id":"a1b2c3d4e5f60718","text":"reading your calendar…"}],"sources":["calendar"],"reading":true}"#
        let decoded = try Backend.Coding.decoder.decode(Backend.Endpoints.OnboardingDreaming.Dreaming.self, from: Data(json.utf8))
        #expect(decoded == answer([("a1b2c3d4e5f60718", "reading your calendar…")]))
    }
}
