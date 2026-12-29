import Foundation
import Observation
@testable import Retrospect
import Testing

/// P02.min: the questions page's rules (order, resume, back, failure, finish once, empty send,
/// unknown keys, no words in what the seam hands back), through `Flows.FirstRun`.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct QuestionsModelTests {
    typealias Key = Flows.QuestionKey

    private let coreKeys: [Key] = [.namePlace, .workingOn, .onYourMind, .careMost, .struggle]

    // MARK: Order and resume

    @Test("0.1 asks the 5 core keys in order, light to deep (F337: the struggle question last), each with words")
    func coreOrder() {
        #expect(Flows.FirstRunQuestion.core.map(\.key) == coreKeys)
        #expect(Flows.FirstRunQuestion.core.allSatisfy { !$0.text.isEmpty })
        #expect(Flows.FirstRunQuestion.core.first?.text == "first, where are you based?")
        #expect(
            Flows.FirstRunQuestion.core.first { $0.key == .struggle }?.text
                == "what's one thing you're really struggling with these days that could be really important?"
        )
        // F337: the four that left for the journal are kept, and none of them is asked
        #expect(Flows.FirstRunQuestion.laterInTheJournal.map(\.key) == [.yearFromNow, .keepMeaning, .yesterday, .people])
        #expect(Flows.FirstRunQuestion.laterInTheJournal.allSatisfy { !$0.text.isEmpty })
        // the new key round-trips by its contract name (the sample flow keeps answers by key)
        #expect(Key(rawValue: "struggle") == .struggle)
        let data = try? JSONEncoder().encode([Key.struggle])
        #expect(data.flatMap { try? JSONDecoder().decode([Key].self, from: $0) } == [.struggle])
    }

    @Test("every core key, and each of the four kept for the journal, is one the answers door knows")
    func coreKeysAreSendable() {
        // a live seam must not ask a key the door refuses (struggle joined the door in FR.b2.struggle)
        // F337: the four that left for the journal keep their door keys, so an answer kept earlier is never refused
        for question in Flows.FirstRunQuestion.core + Flows.FirstRunQuestion.laterInTheJournal {
            #expect(
                Backend.Endpoints.OnboardingAnswer.QuestionKey(rawValue: question.key.rawValue) != nil,
                "\(question.key.rawValue)"
            )
        }
    }

    @Test("fresh starts at the first question; resume starts at the first key not answered")
    func resume() {
        #expect(QuestionsModel(data: ScriptedFirstRun()).question?.key == .namePlace)
        #expect(QuestionsModel(data: SampleFirstRunData(scenario: .questionsResume)).question?.key == .careMost)
        // not a count: a gap earlier in the order is asked first
        let gap = ScriptedFirstRun(answered: [.namePlace, .onYourMind, .careMost])
        #expect(QuestionsModel(data: gap).question?.key == .workingOn)
    }

    @Test("a saved answer moves to the next unanswered question, skipping ones answered before")
    func advancesToNextUnanswered() async {
        let data = ScriptedFirstRun(answered: [.workingOn])
        let model = QuestionsModel(data: data)
        await model.send("sam, in london.")
        #expect(model.question?.key == .onYourMind)
        #expect(data.calls == [.namePlace])
        #expect(model.draft.isEmpty)
    }

    @Test("the bar is the whole first run's: empty on the first question (F322) to 41% on the last; VoiceOver reads 'step n of 5'")
    func progress() async {
        let model = QuestionsModel(data: ScriptedFirstRun(answered: Set(coreKeys.dropFirst().dropLast())))
        #expect(model.stepLabel == "step 1 of 5")
        #expect(model.progress == 0)
        await model.send("sam.")
        #expect(model.stepLabel == "step 5 of 5")
        #expect(abs(model.progress - 0.41) < 0.0001)
        // front-loaded between (`frontLoaded` below), and a host can hand the page its own part of the bar
        #expect(QuestionsModel.progress(index: 1, count: 5) > 0.41 / 4)
        #expect(QuestionsModel(data: ScriptedFirstRun(), flowRange: 0.2 ... 0.6).progress == 0.2)
    }

    @Test("38: the bar is front-loaded: the first answer moves it most, each later one less, always forward, exactly end to end")
    func frontLoaded() {
        let range = 0.2 ... 0.6
        for count in [2, 4, 5, 8, 9] {
            let stops = (0 ..< count).map { QuestionsModel.progress(index: $0, count: count, in: range) }
            let moves = zip(stops.dropFirst(), stops).map { $0 - $1 }
            #expect(moves.allSatisfy { $0 > 0 }, "always forward (\(count))")
            #expect(zip(moves.dropFirst(), moves).allSatisfy { $0 < $1 }, "each step smaller than the one before (\(count))")
            // exactly the ends: no rounding left over, so the next page's bar starts where this one stopped
            #expect(stops.first == range.lowerBound)
            #expect(stops.last == range.upperBound)
        }
        let stops = (0 ..< 8).map { QuestionsModel.progress(index: $0, count: 8, in: range) }
        #expect((stops[1] - stops[0]) > 2 * (stops[7] - stops[6]), "the first answer moves the bar more than twice the last")
        // the curve is the token's: 1 - (1 - step/total)^n inside the range
        let third = 1 - pow(1 - 3.0 / 7.0, RNumber.motionProgressFrontLoad)
        #expect(abs(stops[3] - (0.2 + 0.4 * third)) < 0.0001)
        #expect(RNumber.motionProgressFrontLoad == 1.8)
        // out of range never leaves the range; one question sits at its start
        #expect(QuestionsModel.progress(index: -3, count: 8, in: range) == range.lowerBound)
        #expect(QuestionsModel.progress(index: 99, count: 8, in: range) == range.upperBound)
        #expect(QuestionsModel.progress(index: 0, count: 1, in: range) == range.lowerBound)
    }

    @Test("38: the last question lands exactly on its range's end, no page's part of the bar steps back, and the flow's bar ends exactly full")
    func wholeFlowEndsFull() {
        #expect(QuestionsModel.progress(index: coreKeys.count - 1, count: coreKeys.count) == QuestionsModel.flowProgress.upperBound)
        // each page arrives further along than it started (which page follows which is the host's order, pinned with it)
        #expect([ConnectModel.progress, GettingReadyModel.progress].allSatisfy { $0.to > $0.from })
        // privacy comes before the first question: nothing is filled yet (F322), and nothing steps back
        #expect(PrivacyModel.progress.to == PrivacyModel.progress.from)
        // the episode is made: the last page's bar is full, exactly
        #expect(GettingReadyModel.flowFraction(phase: .making, shown: GettingReadyModel.progress.to) == GettingReadyModel.progress.to)
        #expect(GettingReadyModel.flowFraction(phase: .ready, shown: GettingReadyModel.progress.to) == 1)
    }

    // MARK: Back

    @Test("back shows the previous question with its answer kept, and re-answering moves on to the first unanswered")
    func backKeepsTheAnswer() async {
        let data = ScriptedFirstRun()
        let model = QuestionsModel(data: data)
        await model.send("sam, in london.")
        await model.send("a quieter life.")
        #expect(model.question?.key == .onYourMind)
        #expect(model.answer == nil)

        model.back()
        #expect(model.question?.key == .workingOn)
        #expect(model.answer == "a quieter life.")
        model.back()
        #expect(model.answer == "sam, in london.")
        #expect(!model.canGoBack)
        model.back()
        #expect(model.question?.key == .namePlace)

        await model.send("sam, in leeds now.")
        #expect(model.answer == nil)
        #expect(model.question?.key == .onYourMind)
        #expect(data.calls == [.namePlace, .workingOn, .namePlace])
    }

    @Test("back puts the kept answer in the composer; sent unchanged, it moves on without resending")
    func backPrefillsAndMovesOnUnchanged() async {
        let data = ScriptedFirstRun()
        let model = QuestionsModel(data: data)
        await model.send("sam, in london.")
        await model.send("a quieter life.")

        model.back()
        #expect(model.question?.key == .workingOn)
        #expect(model.draft == "a quieter life.")
        await model.send(model.draft)
        #expect(model.question?.key == .onYourMind)
        #expect(model.draft.isEmpty)
        #expect(data.calls == [.namePlace, .workingOn])

        // two back: the unchanged first answer goes straight on to the first unanswered question
        model.back()
        model.back()
        #expect(model.draft == "sam, in london.")
        await model.send(" sam, in london.\n")
        #expect(model.question?.key == .onYourMind)
        #expect(data.calls == [.namePlace, .workingOn])
    }

    @Test("VoiceOver hears where you are and the new question when it replaces the last")
    func announcement() async {
        let model = QuestionsModel(data: ScriptedFirstRun())
        await model.send("sam.")
        #expect(model.announcement == "step 2 of 5. \(Flows.FirstRunQuestion.core[1].text)")
    }

    @Test("words typed but not sent stay with their question when going back and forth")
    func draftsStayWithTheirQuestion() async {
        let model = QuestionsModel(data: ScriptedFirstRun())
        await model.send("sam.")
        model.draft = "half a thought"
        model.back()
        #expect(model.draft == "sam.")
        model.draft = "sam, really"
        await model.send(model.draft)
        #expect(model.question?.key == .workingOn)
        #expect(model.draft == "half a thought")
    }

    // MARK: Failure

    @Test("a send that isn't kept keeps the words in the composer, shows the offline line and stays put")
    func failureKeepsWords() async {
        let data = ScriptedFirstRun()
        data.failing = true
        let model = QuestionsModel(data: data)
        model.draft = ""
        await model.send("sam, in london.")
        #expect(model.question?.key == .namePlace)
        #expect(model.draft == "sam, in london.")
        #expect(model.offline)
        #expect(model.failures == 1)
        #expect(model.answer == nil)

        data.failing = false
        await model.send(model.draft)
        #expect(!model.offline)
        #expect(model.question?.key == .workingOn)
    }

    @Test("DS-001: only a phone that is offline says offline; another failed save says it didn't go through", arguments: [
        Flows.Failure.unknown, .unreachable, .server, .network,
    ])
    func aFailedSaveSaysOfflineOnlyWhenThePhoneIs(_ failure: Flows.Failure) async {
        let data = ScriptedFirstRun()
        data.failing = true
        data.failure = failure
        let model = QuestionsModel(data: data)
        await model.send("sam, in london.")
        #expect(model.draft == "sam, in london.")
        #expect(model.offline, "the line shows")
        #expect(model.failureLine == (failure == .network ? QuestionsModel.offlineLine : QuestionsModel.refusedLine))
    }

    @Test("a refused answer opens its question with the words in the composer and the refused line; a send clears it and moves on")
    func refusedAnswerOpensOnItsQuestion() async {
        let data = ScriptedFirstRun()
        let model = QuestionsModel(data: data, kept: [.namePlace: "sam", .workingOn: "the app"], refused: [.onYourMind: "words"])
        #expect(model.question?.key == .onYourMind)
        #expect(model.draft == "words")
        #expect(model.offline)
        #expect(model.failureLine == QuestionsModel.refusedLine)

        await model.send(model.draft)

        #expect(!model.offline, "nothing failed here: no line shows")
        #expect(model.question?.key == .careMost)
    }

    @Test("two refused answers each keep their own words: the second comes up with them after the first is sent")
    func twoRefusedAnswersKeepTheirWords() async {
        let data = ScriptedFirstRun()
        let model = QuestionsModel(data: data, kept: [.namePlace: "sam", .workingOn: "the app"], refused: [.onYourMind: "first words", .careMost: "second words"])
        #expect(model.question?.key == .onYourMind)
        #expect(model.draft == "first words")

        await model.send(model.draft)

        #expect(model.question?.key == .careMost)
        #expect(model.draft == "second words")
    }

    @Test("the offline sample keeps the words and never advances")
    func offlineSample() async {
        let model = QuestionsModel(data: SampleFirstRunData(scenario: .questionsOffline, clock: ImmediateTestClock()))
        await model.send("sam.")
        #expect(model.question?.key == .namePlace)
        #expect(model.draft == "sam.")
        #expect(model.offline)
    }

    @Test("a send while one is on its way keeps its words in the composer")
    func sendWhileSending() async {
        let data = ScriptedFirstRun()
        data.holds = true
        let model = QuestionsModel(data: data)
        let first = Task { await model.send("sam.") }
        for _ in 0 ..< 1000 where !data.isHolding {
            await Task.yield()
        }
        #expect(data.isHolding)
        await model.send("and london.")
        #expect(model.draft == "and london.")
        data.release()
        await first.value
        #expect(data.calls == [.namePlace])
        #expect(model.question?.key == .workingOn)
    }

    // MARK: Empty, unknown, finish

    @Test("empty or blank words are never sent")
    func emptySendRefused() async {
        let data = ScriptedFirstRun()
        let model = QuestionsModel(data: data)
        await model.send("")
        await model.send("   \n ")
        #expect(data.calls.isEmpty)
        #expect(model.question?.key == .namePlace)
    }

    @Test("an unknown key decodes as unknown and is never asked")
    func unknownNeverAsked() throws {
        let decoded = try JSONDecoder().decode([Key].self, from: Data(#"["people", "some.new.key"]"#.utf8))
        #expect(decoded == [.people, .unknown])

        let questions = [Flows.FirstRunQuestion(key: .unknown, text: "?")] + Flows.FirstRunQuestion.core
        let model = QuestionsModel(data: ScriptedFirstRun(questions: questions))
        #expect(model.questions.map(\.key) == coreKeys)
        #expect(model.question?.key == .namePlace)
    }

    @Test("answering the last question finishes the seam exactly once and tells the host once")
    func finishOnce() async {
        let data = ScriptedFirstRun(answered: Set(coreKeys.dropLast()))
        let model = QuestionsModel(data: data)
        var done = 0
        model.onDone = { done += 1 }
        #expect(model.question?.key == .struggle)
        await model.send("my sister.")
        await model.appear()
        await model.send("and my dad.")
        #expect(data.finishCount == 1)
        #expect(done == 1)
        #expect(data.calls == [.struggle])
        // words sent after the end are kept, never dropped
        #expect(model.draft == "and my dad.")
    }

    @Test("going back while the last answer is on its way still finishes once (never stuck with nothing to answer)")
    func backDuringLastSendStillFinishes() async {
        let data = ScriptedFirstRun(answered: Set(coreKeys.dropLast()))
        data.holds = true
        let model = QuestionsModel(data: data)
        var done = 0
        model.onDone = { done += 1 }
        let send = Task { await model.send("my sister.") }
        for _ in 0 ..< 1000 where !data.isHolding {
            await Task.yield()
        }
        model.back()
        #expect(model.question?.key == .careMost)
        data.release()
        await send.value
        #expect(data.finishCount == 1)
        #expect(done == 1)
    }

    @Test("opening with everything answered finishes once, however often the page appears")
    func allAnsweredOnOpen() async {
        let data = ScriptedFirstRun(answered: Set(coreKeys))
        let model = QuestionsModel(data: data)
        var done = 0
        model.onDone = { done += 1 }
        await model.appear()
        await model.appear()
        #expect(data.finishCount == 1)
        #expect(done == 1)
        #expect(data.calls.isEmpty)
    }

    @Test("a fresh page does not finish on appear")
    func freshDoesNotFinish() async {
        let data = ScriptedFirstRun()
        let model = QuestionsModel(data: data)
        await model.appear()
        #expect(data.finishCount == 0)
    }

    // MARK: Privacy

    @Test("what the seam hands back carries no words, saved or failed")
    func outcomesCarryNoWords() async {
        let sample = SampleFirstRunData(scenario: .questions, clock: ImmediateTestClock())
        let saved = await sample.answer(.namePlace, text: "sam, in london.", given: .typed)
        sample.isOffline = true
        let failed = await sample.answer(.workingOn, text: "a quieter life.", given: .typed)
        #expect(saved == .saved)
        #expect(failed == .failedKept(.network))
        for outcome in [saved, failed] {
            #expect(ContentCheck.values(in: outcome).isEmpty, "\(outcome) carries content")
        }
    }
}

// MARK: - Test doubles

/// A first run whose answers succeed or fail on the test's word, and can be held mid-send.
@MainActor
@Observable
private final class ScriptedFirstRun: Flows.FirstRun {
    let questions: [Flows.FirstRunQuestion]
    var answeredKeys: Set<Flows.QuestionKey>
    var failing = false
    var failure = Flows.Failure.network
    @ObservationIgnored var holds = false
    @ObservationIgnored private(set) var calls: [Flows.QuestionKey] = []
    @ObservationIgnored private(set) var finishCount = 0
    @ObservationIgnored private var waiting: CheckedContinuation<Void, Never>?

    init(questions: [Flows.FirstRunQuestion] = Flows.FirstRunQuestion.core, answered: Set<Flows.QuestionKey> = []) {
        self.questions = questions
        answeredKeys = answered
    }

    var isHolding: Bool {
        waiting != nil
    }

    func release() {
        waiting?.resume()
        waiting = nil
    }

    func answer(_ key: Flows.QuestionKey, text _: String, given _: Flows.FirstRunQuestion.Given) async -> Flows.AnswerOutcome {
        calls.append(key)
        if holds {
            await withCheckedContinuation { waiting = $0 }
        }
        if failing {
            return .failedKept(failure)
        }
        answeredKeys.insert(key)
        return .saved
    }

    func finishQuestions() async {
        finishCount += 1
    }
}

/// A clock whose sleeps end at once (the sample's pretend save, without waiting).
private struct ImmediateTestClock: Clock {
    typealias Instant = ContinuousClock.Instant

    var now: Instant {
        ContinuousClock.now
    }

    var minimumResolution: Duration {
        .zero
    }

    func sleep(until _: Instant, tolerance _: Duration?) async throws {}
}
