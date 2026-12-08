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
        secondsIn: TimeInterval = 66,
        staying: Bool = true
    ) -> GettingReadyModel {
        let now = start.addingTimeInterval(secondsIn)
        let model = GettingReadyModel(
            firstRun: firstRun ?? RecordingFirstRun(),
            episode: episode,
            listening: listening ?? HeldListening(),
            kept: kept,
            clock: clock,
            now: { now }
        )
        let calls = calls
        model.onAnswered = { _, words in calls.answered.append(words) }
        model.onReady = { calls.ready += 1 }
        // the conversation's tests start where the person chose "or stay, and keep talking" (the mic opens only then)
        if staying {
            model.stayTapped()
        }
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
        let model = GettingReadyModel(firstRun: firstRun, episode: episode, listening: HeldListening(), clock: clock, now: { start })
        model.stayTapped()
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
            let model = GettingReadyModel(firstRun: firstRun, episode: waiting, listening: listening, clock: clock, now: { start })
            model.stayTapped()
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
        let model = GettingReadyModel(firstRun: firstRun, episode: waiting, listening: HeldListening(), clock: clock, now: { start })
        model.stayTapped()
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

    @Test("F021: the mic never opens on arrival; only staying opens it")
    func noMicOnArrival() async {
        let listening = HeldListening()
        let model = make(episode: waiting, listening: listening, staying: false)
        #expect(model.composerMode == .muted)
        #expect(!model.isStaying)
        let page = Task { await model.run() }
        await settle { clock.pendingSleeps >= 1 }
        #expect(listening.listens == 0)
        // the tease covering and uncovering the page never opens it either
        model.setListeningPaused(true)
        model.setListeningPaused(false)
        #expect(listening.listens == 0)
        model.stayTapped()
        #expect(model.isStaying)
        #expect(model.composerMode == .listening)
        #expect(listening.listens == 1)
        model.stayTapped()
        #expect(listening.listens == 1)
        model.pageLeft()
        page.cancel()
    }

    @Test("staying without an ear opens the typed field, never a mic")
    func stayWithoutEar() {
        let model = GettingReadyModel(firstRun: RecordingFirstRun(), episode: waiting, listening: nil, clock: clock, now: { start })
        model.stayTapped()
        #expect(model.isStaying)
        #expect(model.composerMode == .muted)
        #expect(!model.hasEar)
    }

    @Test("once staying: on screen it listens; back to talking after typing listens again; off screen it stops")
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

    @Test("the dreaming callback's words, verbatim: lowercase, no em dashes")
    func callbackCopy() {
        #expect(GettingReadyModel.title == "i'm dreaming about you.")
        #expect(
            GettingReadyModel.body == "this takes a few minutes. go live your day, and i'll let you know when your first story is ready."
        )
        #expect(GettingReadyModel.thinkingLabel == "what i'm thinking about")
        #expect(GettingReadyModel.callMeBack == "call me back")
        #expect(GettingReadyModel.stay == "or stay, and keep talking")
        #expect(GettingReadyModel.arrival == "\(GettingReadyModel.title) \(GettingReadyModel.body)")
        let words = [
            GettingReadyModel.title, GettingReadyModel.body, GettingReadyModel.thinkingLabel, GettingReadyModel.callMeBack,
            GettingReadyModel.stay, LiveStoryCallback.title, LiveStoryCallback.fallbackBody,
        ] + GettingReadyModel.neutralThoughts
        for line in words {
            #expect(line == line.lowercased())
            #expect(!line.contains("\u{2014}"))
        }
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

    // MARK: Call me back, quiet and the way out

    private func makeLeaving(
        episode: any Flows.FirstEpisode,
        firstRun: RecordingFirstRun? = nil,
        listening: HeldListening? = nil,
        callback: RecordingCallback? = nil,
        leaves: LeaveCount
    ) -> GettingReadyModel {
        let now = start.addingTimeInterval(66)
        let model = GettingReadyModel(
            firstRun: firstRun ?? RecordingFirstRun(), episode: episode, listening: listening, callback: callback ?? RecordingCallback(),
            clock: clock, now: { now }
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

    @Test("call me back, never asked: iOS is asked once, the callback is armed, and the person leaves once, at once")
    func callMeBackAsksThenLeaves() async {
        let callback = RecordingCallback(permission: .notDetermined)
        let leaves = LeaveCount()
        let listening = HeldListening()
        let model = makeLeaving(episode: waiting, listening: listening, callback: callback, leaves: leaves)
        #expect(model.phase == .making, "no time gate: the way out is there from the first frame")
        #expect(model.leaveTitle == GettingReadyModel.callMeBack)
        await model.callMeBackTapped()
        await model.callMeBackTapped()
        #expect(callback.requests == 1)
        #expect(callback.arms == 1)
        #expect(callback.armedWith != nil, "the answers go with it, for the notification's line")
        #expect(leaves.count == 1)
        #expect(listening.listens == 0, "leaving never opened the mic")
        #expect(calls.ready == 0)
    }

    @Test("call me back, already allowed or refused: nothing is asked, and the person just leaves")
    func callMeBackAskedBefore() async {
        for permission in [Flows.NotificationPermission.granted, .denied] {
            let callback = RecordingCallback(permission: permission)
            let leaves = LeaveCount()
            let model = makeLeaving(episode: waiting, callback: callback, leaves: leaves)
            await model.callMeBackTapped()
            #expect(callback.requests == 0)
            #expect(callback.arms == 1)
            #expect(leaves.count == 1)
        }
    }

    @Test("call me back while staying: the mic closes as the person leaves")
    func callMeBackWhileStaying() async {
        let listening = HeldListening()
        let leaves = LeaveCount()
        let model = makeLeaving(episode: waiting, listening: listening, leaves: leaves)
        let page = Task { await model.run() }
        model.stayTapped()
        await settle { listening.listens == 1 }
        await model.callMeBackTapped()
        #expect(listening.stops >= 1)
        #expect(leaves.count == 1)
        page.cancel()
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
        #expect(early.thought?.text == "a quiet week.")
        #expect(early.episodeProgress == 0)
        let asked = episode.refreshes
        clock.advance(by: .seconds(60))
        await settle { false }
        #expect(episode.refreshes == asked)
        #expect(calls.ready == 0)
        page.cancel()
    }

    @Test("a quiet week has nothing to call back about: the button goes to the journal, asks nothing, arms nothing")
    func quietJustLeaves() async {
        let callback = RecordingCallback(permission: .notDetermined)
        let leaves = LeaveCount()
        let model = makeLeaving(episode: HeldEpisode(.quiet(line: "a quiet week.")), callback: callback, leaves: leaves)
        #expect(model.leaveTitle == GettingReadyModel.journalPill)
        await model.callMeBackTapped()
        #expect(callback.requests == 0)
        #expect(callback.arms == 0)
        #expect(leaves.count == 1)
    }

    @Test("without an ear the page is typed: muted on arrival, listening is a no-op, and answers still go in")
    func typedPage() async {
        let firstRun = RecordingFirstRun()
        let leaves = LeaveCount()
        let model = makeLeaving(episode: waiting, firstRun: firstRun, listening: nil, leaves: leaves)
        #expect(model.composerMode == .muted)
        #expect(!model.hasEar)
        let page = Task { await model.run() }
        model.stayTapped()
        model.setComposerMode(.listening)
        model.setComposerMode(.muted)
        await model.sendTyped("the investor call")
        #expect(model.phase == .making)
        #expect(firstRun.sent.map(\.key) == [.thisWeek])
        #expect(firstRun.sent.map(\.given) == [.typed])
        page.cancel()
    }

    @Test("a quiet page still keeps typed answers")
    func quietKeepsAnswers() async {
        let firstRun = RecordingFirstRun()
        let model = GettingReadyModel(
            firstRun: firstRun, episode: HeldEpisode(.quiet(line: "a quiet week.")), listening: nil, clock: clock, now: { start }
        )
        #expect(model.phase == .quiet(line: "a quiet week."))
        await model.sendTyped("a slow week")
        #expect(firstRun.sent.count == 1)
        #expect(firstRun.sent.first?.given == .typed)
    }

    @Test("ready hands off once: onReady once, and call me back after it does nothing")
    func readyThenCallMeBack() async {
        let episode = waiting
        let callback = RecordingCallback(permission: .notDetermined)
        let leaves = LeaveCount()
        let model = makeLeaving(episode: episode, listening: HeldListening(), callback: callback, leaves: leaves)
        let page = Task { await model.run() }
        episode.state = SampleFirstEpisode.readyState
        await tick(10) { model.phase == .ready }
        #expect(model.phase == .ready)
        #expect(calls.ready == 1)
        await model.callMeBackTapped()
        #expect(leaves.count == 0)
        #expect(callback.requests == 0)
        #expect(callback.arms == 0)
        page.cancel()
    }

    @Test("leaving first keeps ready from firing afterwards")
    func leaveThenReady() async {
        let episode = waiting
        let leaves = LeaveCount()
        let model = makeLeaving(episode: episode, listening: HeldListening(), leaves: leaves)
        await model.callMeBackTapped()
        let page = Task { await model.run() }
        episode.state = SampleFirstEpisode.readyState
        await tick(10) { episode.refreshes >= 1 }
        #expect(leaves.count == 1)
        #expect(calls.ready == 0)
        page.cancel()
    }
}

/// A call back that records what the page asked of it.
@MainActor
private final class RecordingCallback: Flows.StoryCallback {
    var granted: Flows.NotificationPermission
    private(set) var requests = 0
    private(set) var arms = 0
    private(set) var armedWith: [Flows.QuestionKey: String]?

    init(permission: Flows.NotificationPermission = .granted) {
        granted = permission
    }

    func permission() async -> Flows.NotificationPermission {
        granted
    }

    func requestPermission() async {
        requests += 1
        granted = .granted
    }

    func arm(answers: [Flows.QuestionKey: String]) {
        arms += 1
        armedWith = answers
    }
}

// MARK: - The thoughts (dreaming callback): from the person's own answers; and the read's seam (change 48), kept for now.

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

    @Test("thoughts come from the person's answers: what it was about, then a short quote of their words, in order")
    func thoughtsFromAnswers() {
        let thoughts = GettingReadyModel.thoughts(from: [
            .namePlace: "London, for now",
            .workingOn: "A small studio's first app and deciding when to show it to people",
            .struggle: "sleep, mostly",
        ])
        #expect(thoughts.map(\.text) == [
            "what you said about what you're working on",
            "\u{201C}a small studio's first app and\u{2026}\u{201D}",
            "what you said about what you're carrying",
            "what you said about where you are",
            "\u{201C}london\u{201D}",
        ])
        #expect(Set(thoughts.map(\.id)).count == thoughts.count)
        #expect(!thoughts.contains { $0.text.contains("sleep") }, "what they struggle with is named, never quoted")
    }

    @Test("a quote is the first clause, at most six words, lowercase; blank answers give nothing")
    func fragments() {
        #expect(GettingReadyModel.fragment(of: "The investor call. Then the board") == "the investor call")
        #expect(GettingReadyModel.fragment(of: "one two three four five six seven") == "one two three four five six\u{2026}")
        #expect(GettingReadyModel.fragment(of: "  ...  sleep\u{2014}mostly") == "sleep")
        #expect(GettingReadyModel.fragment(of: "  ") == nil)
        #expect(GettingReadyModel.thoughts(from: [.workingOn: "   "]).map(\.text) == GettingReadyModel.neutralThoughts)
    }

    @Test("no answers: the neutral thoughts, and the first one is on screen from the first frame")
    func neutralThoughts() {
        #expect(GettingReadyModel.neutralThoughts == ["how your days usually go", "what you come back to", "what you want more of"])
        let model = GettingReadyModel(firstRun: RecordingFirstRun(), episode: HeldEpisode(.waiting(since: Date())), listening: nil)
        #expect(model.thoughts.map(\.text) == GettingReadyModel.neutralThoughts)
        #expect(model.thought?.text == "how your days usually go")
        model.showNextThought()
        #expect(model.thought?.text == "what you come back to")
    }

    @Test("one thought at a time: each held lineHold, then the next, round again")
    func thinkCycles() async {
        let clock = TestClock()
        let model = GettingReadyModel(
            firstRun: RecordingFirstRun(), episode: HeldEpisode(.waiting(since: Date())), listening: nil, clock: clock
        )
        let task = Task { await model.think() }
        for expected in ["how your days usually go", "what you come back to", "what you want more of", "how your days usually go"] {
            for _ in 0 ..< 50 {
                await Task.yield()
            }
            #expect(model.thought?.text == expected)
            clock.advance(by: GettingReadyModel.lineHold)
        }
        task.cancel()
    }

    @Test("an answer kept here (this week) joins the thoughts; the one on screen keeps its place")
    func thisWeekJoins() async {
        let model = GettingReadyModel(
            firstRun: RecordingFirstRun(), episode: HeldEpisode(.waiting(since: Date())), listening: nil, answers: [.workingOn: "the app"]
        )
        let before = model.thought
        await model.sendTyped("the investor call")
        #expect(model.thoughts.map(\.text).contains("what you said about this week"))
        #expect(model.thoughts.map(\.text).contains("\u{201C}the investor call\u{201D}"))
        #expect(model.thought == before)
    }

    @Test("the scenarios' names stay for the films; the slow read thinks the neutral thoughts")
    func scenarios() {
        #expect(GettingReadyScenario.allCases.map(\.rawValue) == ["getting-ready", "getting-ready-still", "getting-ready-slow-read"])
        #expect(GettingReadyScenario.slowRead.answers.isEmpty)
        #expect(!GettingReadyScenario.gettingReady.answers.isEmpty)
    }

    @Test("no dreaming seam: never a line")
    func noDreaming() async {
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
