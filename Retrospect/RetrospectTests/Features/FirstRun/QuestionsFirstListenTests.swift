import Foundation
import Observation
@testable import Retrospect
import Testing

/// F320 (founder, 16 Nov: "the listening thing on the first question is broken"): on the first question the bar
/// flipped between "listening…" and "type your answer…" and nothing was ever heard. The cause: the app went
/// inactive for a moment under the first listen (Control Centre, a system prompt), which closed the ear during the
/// breath before the first word; the sample ear had already counted its answer as said, so every later tap
/// listened to nothing for a second and gave up. Live, iOS's own mic and speech prompts did the same closing.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct QuestionsFirstListenTests {
    @MainActor
    private final class Heard {
        var events: [Flows.Heard] = []

        func collect(_ stream: AsyncStream<Flows.Heard>) async {
            for await event in stream {
                events.append(event)
            }
        }
    }

    private func settle(_ condition: () -> Bool) async {
        for _ in 0 ..< 5000 where !condition() {
            await Task.yield()
        }
        #expect(condition())
    }

    @Test("a listen cut before the first word leaves the whole answer to hear on the next listen")
    func cutBeforeTheFirstWord() async {
        let clock = TestClock()
        let ear = SampleListening(clock: clock, utterance: ["i'm in", "london."], quietEnds: true)
        // the first listen: cut during the breath before the first word (the stream is held, so only the stop ends it)
        let cut = ear.listen()
        await settle { clock.pendingSleeps == 1 }
        ear.stop()
        await settle { clock.pendingSleeps == 0 }
        withExtendedLifetime(cut) {}
        // the next listen says it all
        let heard = Heard()
        let stream = ear.listen()
        let task = Task { await heard.collect(stream) }
        await settle { clock.pendingSleeps == 1 }
        clock.advance(by: SampleListening.firstWordAfter)
        await settle { heard.events.count == 1 && clock.pendingSleeps == 1 }
        clock.advance(by: SampleListening.wordGap)
        await settle { heard.events.count == 2 && clock.pendingSleeps == 1 }
        clock.advance(by: SampleListening.endAfter)
        await task.value
        #expect(heard.events == [.partial(["i'm in"]), .partial(["i'm in", "london."]), .ended])
    }

    @Test("once a word has been heard the answer is said: listening again hears nothing new and ends after a quiet")
    func saidOnce() async {
        let clock = TestClock()
        let ear = SampleListening(clock: clock, utterance: ["i'm in", "london."], quietEnds: true)
        let first = Heard()
        let firstStream = ear.listen()
        let firstTask = Task { await first.collect(firstStream) }
        await settle { clock.pendingSleeps == 1 }
        clock.advance(by: SampleListening.firstWordAfter)
        await settle { first.events.count == 1 }
        ear.stop()
        await firstTask.value
        await settle { clock.pendingSleeps == 0 }
        let second = Heard()
        let secondStream = ear.listen()
        let secondTask = Task { await second.collect(secondStream) }
        await settle { clock.pendingSleeps == 1 }
        clock.advance(by: SampleListening.endAfter)
        await secondTask.value
        #expect(second.events == [.ended])
    }

    @Test("the live ear is asking from its first listen until iOS's prompts are answered")
    func liveEarAsks() async {
        let recognizer = ScriptedRecognizer()
        let ear = LiveListening(recognizer: recognizer, clock: TestClock(), log: Platform.Log.Recorder())
        #expect(!ear.isAskingAccess)
        let stream = ear.listen()
        #expect(ear.isAskingAccess)
        await settle { recognizer.starts == 1 }
        #expect(!ear.isAskingAccess)
        ear.stop()
        withExtendedLifetime(stream) {}
    }

    @Test("F321: the sample ear has a voice level for the glow, a peak on each word that falls quiet")
    func sampleLevel() {
        #expect(SampleListening.level(sinceWord: 0) == SampleListening.wordLevel)
        #expect(SampleListening.level(sinceWord: 0.2) < SampleListening.level(sinceWord: 0.1))
        #expect(SampleListening.level(sinceWord: 2) < 0.01)
        #expect(SampleListening.level(sinceWord: -1) == SampleListening.wordLevel)
        // closed, there is no level: the bars rest
        #expect(SampleListening(clock: TestClock()).level == nil)
    }

    @Test("the scene only covered by iOS's own permission prompt is not the person leaving; the background always is")
    func leaves() {
        #expect(!QuestionsModel.leaves(inactive: true, asking: true))
        #expect(QuestionsModel.leaves(inactive: true, asking: false))
        #expect(QuestionsModel.leaves(inactive: false, asking: true))
        #expect(QuestionsModel.leaves(inactive: false, asking: false))
    }

    @Test("the first question keeps listening behind the mic prompt, and hears the answer once it is allowed")
    func listensBehindThePrompt() async {
        let ear = AskingEar()
        let data = AskingFirstRun(ear: ear)
        let model = QuestionsModel(data: data)
        await model.appear()
        #expect(model.composer == .listening)
        // iOS shows its prompt: the app is inactive, the ear is asking
        ear.isAskingAccess = true
        model.sceneLeft(inactive: true)
        #expect(model.composer == .listening)
        #expect(ear.stops == 0)
        // allowed: the app is active again, the same listen carries on and hears
        ear.isAskingAccess = false
        model.sceneReturned()
        #expect(ear.listens == 1)
        ear.say(.partial(["the", "bay", "area"]))
        await settle { model.heardText == "the bay area" }
        #expect(model.composer == .listening)
    }

    @Test("covered by anything else, or sent to the background, the ear closes and listens again on return")
    func closesWhenTheAppLeaves() async {
        let ear = AskingEar()
        let data = AskingFirstRun(ear: ear)
        let model = QuestionsModel(data: data)
        await model.appear()
        model.sceneLeft(inactive: true)
        #expect(model.composer == .typing)
        model.sceneReturned()
        #expect(model.composer == .listening)
        #expect(ear.listens == 2)
        // the prompt up, then the app sent to the background: that is leaving
        ear.isAskingAccess = true
        model.sceneLeft()
        #expect(model.composer == .typing)
    }
}

/// An ear that can be asking iOS for access.
@MainActor
private final class AskingEar: Flows.Listening {
    var isAskingAccess = false
    private(set) var listens = 0
    private(set) var stops = 0
    private var continuation: AsyncStream<Flows.Heard>.Continuation?

    func listen() -> AsyncStream<Flows.Heard> {
        listens += 1
        let (stream, continuation) = AsyncStream.makeStream(of: Flows.Heard.self)
        self.continuation = continuation
        return stream
    }

    func finish() {
        continuation?.yield(.ended)
        continuation?.finish()
        continuation = nil
    }

    func stop() {
        stops += 1
        continuation?.finish()
        continuation = nil
    }

    func say(_ event: Flows.Heard) {
        continuation?.yield(event)
    }
}

@MainActor
@Observable
private final class AskingFirstRun: Flows.FirstRun {
    let questions = Flows.FirstRunQuestion.core
    var answeredKeys: Set<Flows.QuestionKey> = []
    @ObservationIgnored private let ear: AskingEar

    init(ear: AskingEar) {
        self.ear = ear
    }

    func listening(for _: Flows.QuestionKey) -> (any Flows.Listening)? {
        ear
    }

    func answer(_ key: Flows.QuestionKey, text _: String, given _: Flows.FirstRunQuestion.Given) async -> Flows.AnswerOutcome {
        answeredKeys.insert(key)
        return .saved
    }

    func finishQuestions() async {}
}
