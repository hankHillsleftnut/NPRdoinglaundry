import Foundation
import Observation
@testable import Retrospect
import Testing

/// WK.onboarding-voice: the questions as a conversation. Retro asks, the person answers, the ear's quiet accepts
/// it, Retro reflects it back, then asks the next. Commands in the words are done, never sent; the reflection
/// never stalls the turn (`VoiceTiming.reflectTimeout`, then the page's own line).
/// F339: the ear is closed whenever Retro speaks and opens a short tail after. F338: a line with no audio is shown
/// silently, never spoken by the phone.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct QuestionsVoiceTests {
    typealias Key = Flows.QuestionKey
    private let first = Flows.FirstRunQuestion.core[0].text
    private let second = Flows.FirstRunQuestion.core[1].text

    /// The page open, Retro's first question said, the ear listening clean.
    private func open(_ data: VoicedFirstRun, clock: (any Clock<Duration>)? = nil) async -> QuestionsModel {
        let model = QuestionsModel(data: data)
        if let clock {
            model.clock = clock
        }
        model.earTail = .zero
        await model.appear()
        await until { model.phase == .listening }
        return model
    }

    private func answer(_ ear: TalkingEar, _ words: String...) {
        for word in words {
            ear.word(word)
        }
        ear.say(.ended)
    }

    // MARK: Question, answer, pause, reflection, next

    @Test("an accepted answer is sent as voice; Retro reflects it back, and only then asks the next question")
    func reflectsThenNext() async {
        let data = VoicedFirstRun()
        var spokenOn: [(String, Key?)] = []
        let model = await open(data)
        data.speaker.onSpeak = { spokenOn.append(($0, model.question?.key)) }
        answer(data.ear, "i'm in", "london.")
        await until { model.question?.key == .workingOn && model.phase == .listening }
        #expect(data.sent == [Sent(key: .namePlace, text: "i'm in london.", given: .voice)])
        #expect(data.speaker.lines == [first, "you're in london. got it.", second])
        // the reflection is said while the answered question is still on screen
        #expect(spokenOn.first?.0 == "you're in london. got it.")
        #expect(spokenOn.first?.1 == .namePlace)
        #expect(data.reflected == [ReflectCall(question: first, answer: "i'm in london.")])
    }

    @Test("the reflect door failing: the page says its own 'got it. thank you.' and moves on")
    func failedReflectFallsBack() async {
        let data = VoicedFirstRun()
        data.reflection = { nil }
        let model = await open(data)
        answer(data.ear, "london.")
        await until { model.question?.key == .workingOn && model.phase == .listening }
        #expect(data.speaker.lines == [first, VoiceRules.fallbackReflection, second])
    }

    @Test("the reflect door slower than its timeout: the page's own line, at the timeout on the clock, never later")
    func slowReflectTimesOut() async {
        let data = VoicedFirstRun()
        data.reflection = {
            try? await Task.sleep(for: .seconds(3600))
            return "too late"
        }
        let clock = TestClock()
        let model = await open(data, clock: clock)
        answer(data.ear, "london.")
        await until { !data.reflected.isEmpty }
        for _ in 0 ..< 200 {
            await Task.yield()
        }
        clock.advance(by: VoiceTiming.reflectTimeout - .milliseconds(100))
        for _ in 0 ..< 200 {
            await Task.yield()
        }
        #expect(model.question?.key == .namePlace, "still waiting before the timeout is up")
        clock.advance(by: .milliseconds(100))
        await until { model.question?.key == .workingOn && model.phase == .listening }
        #expect(data.speaker.lines == [first, VoiceRules.fallbackReflection, second])
        #expect(!data.speaker.lines.contains("too late"))
    }

    // MARK: Commands

    @Test("\"skip\": nothing is sent, Retro says so, and asks the next question")
    func skip() async {
        let data = VoicedFirstRun()
        let model = await open(data)
        answer(data.ear, "skip")
        await until { model.question?.key == .workingOn && model.phase == .listening }
        #expect(data.sent.isEmpty)
        #expect(model.skippedKeys == [.namePlace])
        #expect(data.speaker.lines == [first, VoiceRules.skipLine, second])
    }

    @Test("\"can you repeat that?\": the question again, nothing sent")
    func repeatQuestion() async {
        let data = VoicedFirstRun()
        let model = await open(data)
        answer(data.ear, "can you", "repeat that?")
        await until { data.speaker.lines.count == 2 && model.phase == .listening }
        #expect(data.speaker.lines == [first, first])
        #expect(data.sent.isEmpty)
        #expect(model.question?.key == .namePlace)
        #expect(model.heard.isEmpty)
    }

    @Test("a question back to Retro gets a reply, then it listens again; nothing sent")
    func askedBack() async {
        let data = VoicedFirstRun()
        let model = await open(data)
        answer(data.ear, "why do you", "ask?")
        await until { data.speaker.lines.count == 2 && model.phase == .listening }
        #expect(data.speaker.lines == [first, VoiceRules.askedBackLine])
        #expect(data.sent.isEmpty)
    }

    @Test("\"hold on\" alone: nothing sent, still listening, Retro says nothing")
    func holdOn() async {
        let data = VoicedFirstRun()
        let model = await open(data)
        let listens = data.ear.listens
        answer(data.ear, "hold on")
        await until { data.ear.listens == listens + 1 }
        #expect(data.sent.isEmpty)
        #expect(model.phase == .listening)
        #expect(data.speaker.lines == [first])
    }

    @Test("\"go back\": the last question again, listening for a new answer that replaces the old one")
    func goBack() async {
        let data = VoicedFirstRun()
        let model = await open(data)
        answer(data.ear, "london.")
        await until { model.question?.key == .workingOn && model.phase == .listening }
        answer(data.ear, "go back")
        await until { model.question?.key == .namePlace && model.phase == .listening }
        #expect(model.answer == "london.")
        #expect(model.draft.isEmpty)
        answer(data.ear, "paris,", "actually no,", "berlin.")
        await until { model.question?.key == .workingOn && data.sent.count == 2 }
        #expect(data.sent.map(\.text) == ["london.", "paris, actually no, berlin."])
        #expect(data.sent.allSatisfy { $0.key == .namePlace && $0.given == .voice })
    }

    @Test("\"…, that's it\" ends the answer without the marker")
    func thatsIt() async {
        let data = VoicedFirstRun()
        let model = await open(data)
        answer(data.ear, "london,", "that's it")
        await until { model.question?.key == .workingOn }
        #expect(data.sent.first?.text == "london")
    }

    // MARK: F339: the mic is off while Retro speaks

    @Test("F339: while Retro asks the question the ear is closed, so its own voice can never be the answer")
    func earClosedWhileAsking() async {
        let data = VoicedFirstRun()
        data.speaker.holds = true
        let model = QuestionsModel(data: data)
        model.earTail = .zero
        await model.appear()
        #expect(model.phase == .questionSpeaking)
        #expect(model.retroSpeaks)
        #expect(!data.ear.isOpen, "the mic is off while Retro speaks")
        #expect(data.ear.listens == 0)
        // what the room would have carried back to the mic goes nowhere
        data.ear.word("first where are you based")
        for _ in 0 ..< 200 {
            await Task.yield()
        }
        #expect(model.heard.isEmpty)
        #expect(model.phase == .questionSpeaking)
        #expect(data.speaker.stops == 0)
        // Retro finishes: only now does the ear open, clean
        data.speaker.finish()
        await until { model.phase == .listening && data.ear.isOpen }
        #expect(data.ear.listens == 1)
        #expect(model.heard.isEmpty)
    }

    @Test("F339: the ear opens a short tail after Retro's voice ends, not the moment it ends")
    func earOpensAfterTheTail() async {
        let data = VoicedFirstRun()
        let clock = TestClock()
        let model = QuestionsModel(data: data)
        model.clock = clock
        await model.appear()
        await until { clock.pendingSleeps == 1 }
        #expect(data.speaker.lines == [first])
        #expect(model.phase == .questionSpeaking, "the voice has ended; the tail has not")
        #expect(!data.ear.isOpen)
        clock.advance(by: VoiceTiming.earOpensAfterVoice - .milliseconds(1))
        for _ in 0 ..< 200 {
            await Task.yield()
        }
        #expect(!data.ear.isOpen)
        clock.advance(by: .milliseconds(1))
        await until { data.ear.isOpen }
        #expect(model.phase == .listening)
    }

    @Test("F339: through a whole conversation (questions, reflections, repeat, skip, the nudge) the ear is never open while Retro's voice is")
    func neverBothAtOnce() async {
        let data = VoicedFirstRun()
        let both = Overlap()
        data.speaker.overlap = both
        data.ear.overlap = both
        data.speaker.takesTime = true
        let clock = TestClock()
        let model = QuestionsModel(data: data)
        model.clock = clock
        model.earTail = .zero
        await model.appear()
        await until { model.phase == .listening && data.ear.isOpen }
        let listens = data.ear.listens
        await until { clock.pendingSleeps == 1 }
        clock.advance(by: VoiceTiming.silentNudgeAfter)
        await until { data.speaker.lines.last == VoiceRules.nudgeLine && data.ear.listens == listens + 1 && data.ear.isOpen }
        #expect(!model.nudging)
        #expect(model.phase == .listening)
        answer(data.ear, "can you", "repeat that?")
        await until { data.speaker.lines.count == 3 && model.phase == .listening && data.ear.isOpen }
        answer(data.ear, "i'm in", "london.")
        await until { model.question?.key == .workingOn && model.phase == .listening && data.ear.isOpen }
        answer(data.ear, "skip")
        await until { model.skippedKeys.contains(.workingOn) && model.phase == .listening && data.ear.isOpen }
        #expect(data.speaker.lines.count >= 7)
        #expect(both.violations == 0, "the mic was open while Retro spoke")
        #expect(both.checks > 10)
    }

    @Test("F339: \"take your time.\" shows as Retro speaking, and what the mic would hear of it is never an answer")
    func nudgeClosesTheEar() async {
        let data = VoicedFirstRun()
        let clock = TestClock()
        let model = await open(data, clock: clock)
        data.speaker.holds = true
        await until { clock.pendingSleeps == 1 }
        clock.advance(by: VoiceTiming.silentNudgeAfter)
        await until { data.speaker.lines.last == VoiceRules.nudgeLine }
        #expect(model.nudging && model.retroSpeaks)
        #expect(!data.ear.isOpen)
        data.ear.word("take your time")
        for _ in 0 ..< 200 {
            await Task.yield()
        }
        #expect(model.heard.isEmpty)
        data.speaker.finish()
        await until { data.ear.isOpen }
        #expect(!model.nudging && !model.retroSpeaks)
        #expect(data.sent.isEmpty)
    }

    @Test("a tap on the bar while Retro asks stops it at once, and the ear opens for the person (cutting in)")
    func tapCutsIn() async {
        let data = VoicedFirstRun()
        data.speaker.holds = true
        let model = QuestionsModel(data: data)
        await model.appear()
        #expect(model.phase == .questionSpeaking)
        model.interruptSpeech()
        #expect(data.speaker.stops == 1)
        #expect(model.phase == .listening)
        #expect(data.ear.isOpen)
        #expect(model.composer == .listening)
        data.ear.word("i'm in london")
        await until { model.heardText == "i'm in london" }
    }

    @Test("F320: the mic turned off while Retro asks: Retro stops, the page types, and no ear opens later")
    func micOffWhileAsking() async {
        let data = VoicedFirstRun()
        data.speaker.holds = true
        let model = QuestionsModel(data: data)
        await model.appear()
        model.typeInstead()
        #expect(model.composer == .typing)
        #expect(!model.retroSpeaks)
        #expect(data.speaker.stops == 1)
        for _ in 0 ..< 200 {
            await Task.yield()
        }
        #expect(!data.ear.isOpen)
        #expect(data.ear.listens == 0)
    }

    // MARK: F338: no audio is shown silently, never the phone's own voice

    @Test("F338: the voice door failing: the question is on screen and the ear opens at once; the reflection is shown, read, then the next question")
    func silentVoiceShowsTheWords() async {
        let data = VoicedFirstRun()
        data.speaker.result = .silent
        let clock = TestClock()
        let model = QuestionsModel(data: data)
        model.clock = clock
        await model.appear()
        // no audio for the question: no tail to wait for, the ear opens straight away
        await until { model.phase == .listening && data.ear.isOpen }
        #expect(model.silentLine == nil, "the question is already on screen")
        answer(data.ear, "i'm in", "london.")
        await until { model.silentLine != nil }
        #expect(model.silentLine == "you're in london. got it.")
        #expect(model.question?.key == .namePlace, "shown while the answered question is still up")
        clock.advance(by: VoiceTiming.reading("you're in london. got it.") - .milliseconds(1))
        for _ in 0 ..< 200 {
            await Task.yield()
        }
        #expect(model.question?.key == .namePlace)
        clock.advance(by: .milliseconds(1))
        await until { model.question?.key == .workingOn && model.phase == .listening }
        #expect(model.silentLine == nil)
    }

    @Test("F338: a line stopped by a tap is not shown as if the voice had failed")
    func stoppedIsNotSilent() async {
        let data = VoicedFirstRun()
        let model = await open(data)
        data.speaker.holds = true
        answer(data.ear, "london.")
        await until { model.phase == .reflecting && data.speaker.lines.count == 2 }
        model.interruptSpeech()
        await until { model.question?.key == .workingOn }
        #expect(model.silentLine == nil)
    }

    @Test("F338: the page asks for the questions' and Retro's own lines' audio as it opens")
    func preparesTheFixedLines() async {
        let data = VoicedFirstRun()
        _ = await open(data)
        #expect(data.speaker.prepared == Flows.FirstRunQuestion.core.map(\.text) + VoiceRules.spokenLines)
    }

    @Test("a silent line reads for a beat plus its length, and never longer than the cap")
    func readingTime() {
        #expect(VoiceTiming.reading("") == VoiceTiming.silentLineBeat)
        #expect(VoiceTiming.reading("got it. thank you.") == VoiceTiming.silentLineBeat + VoiceTiming.silentLinePerCharacter * 18)
        #expect(VoiceTiming.reading(String(repeating: "a", count: 500)) == VoiceTiming.silentLineLongest)
    }

    @Test("an interruption (a call, the app backgrounded) keeps the words, and listening carries on from them on return")
    func interruption() async {
        let data = VoicedFirstRun()
        let model = await open(data)
        data.ear.word("i'm in")
        await until { !model.heard.isEmpty }
        model.sceneLeft()
        #expect(model.composer == .typing)
        #expect(model.draft == "i'm in")
        #expect(model.phase == .typing)
        model.sceneReturned()
        #expect(model.composer == .listening)
        #expect(model.heardText == "i'm in")
        data.ear.word("london.")
        data.ear.say(.ended)
        await until { !data.sent.isEmpty }
        // words carried over the interruption were spoken: still a voice answer
        #expect(data.sent.first == Sent(key: .namePlace, text: "i'm in london.", given: .voice))
    }

    // MARK: Honest failures and VoiceOver

    @Test("O7: an answer over 8,000 characters says it's too long (never offline), keeps the words, sends nothing")
    func tooLong() async {
        let data = VoicedFirstRun()
        let model = await open(data)
        let words = String(repeating: "a", count: 8001)
        model.typeInstead()
        await model.send(words)
        #expect(data.sent.isEmpty)
        #expect(model.offline)
        #expect(model.failureLine == VoiceRules.tooLongLine)
        #expect(model.failureLine != QuestionsModel.offlineLine)
        #expect(model.draft == words)
        await until { data.speaker.lines.last == VoiceRules.tooLongLine }
    }

    @Test("O6: the mic or speech refused: the page knows, so it can say so with a Settings link")
    func micRefused() async {
        let data = VoicedFirstRun()
        data.refused = true
        let model = QuestionsModel(data: data)
        await model.appear()
        #expect(model.micRefused)
    }

    @Test("A5: under VoiceOver the reflection is an announcement, and the page waits for it before moving on")
    func voiceOverCue() async {
        let data = VoicedFirstRun()
        let clock = TestClock()
        let model = QuestionsModel(data: data)
        model.clock = clock
        model.voiceOver = true
        model.autoListens = false
        var announced: [String] = []
        model.announce = { announced.append($0) }
        await model.appear()
        model.talkInstead()
        answer(data.ear, "london.")
        await until { announced == ["you're in london. got it."] }
        #expect(model.question?.key == .namePlace, "the cue plays before the page moves on")
        #expect(data.speaker.lines.isEmpty, "Retro never talks over VoiceOver")
        clock.advance(by: VoiceTiming.voiceOverCue)
        await until { model.question?.key == .workingOn }
    }

    @Test("typed answers move straight on, with no spoken reflection")
    func typedNoReflection() async {
        let data = VoicedFirstRun()
        let model = await open(data)
        model.typeInstead()
        await model.send("london")
        #expect(data.sent == [Sent(key: .namePlace, text: "london", given: .typed)])
        #expect(model.question?.key == .workingOn)
        #expect(data.speaker.lines == [first])
    }

    // MARK: Helpers

    private func until(_ condition: () -> Bool) async {
        for _ in 0 ..< 20000 where !condition() {
            await Task.yield()
        }
    }
}

// MARK: - Test doubles

private struct Sent: Equatable {
    let key: Flows.QuestionKey
    let text: String
    let given: Flows.FirstRunQuestion.Given
}

private struct ReflectCall: Equatable {
    let question: String
    let answer: String
}

/// Counts every moment the ear and Retro's voice were both on (F339: there must be none).
@MainActor
private final class Overlap {
    var speaking = false
    var listening = false
    private(set) var violations = 0
    private(set) var checks = 0

    func check() {
        checks += 1
        if speaking, listening {
            violations += 1
        }
    }
}

/// Retro's voice, recorded. `holds` keeps it talking until `finish()` (it ends) or `stop()` (it is cut off).
@MainActor
private final class SpyVoice: Platform.Speech.Speaking {
    private(set) var lines: [String] = []
    private(set) var stops = 0
    private(set) var prepared: [String] = []
    var holds = false
    /// The line takes a few turns of the run loop to say, so an ear opened too early would overlap it.
    var takesTime = false
    var result: Platform.Speech.Spoken = .heard
    var overlap: Overlap?
    var onSpeak: (String) -> Void = { _ in }
    private var waiting: CheckedContinuation<Platform.Speech.Spoken, Never>?

    func prepare(_ lines: [String]) {
        prepared += lines
    }

    func speak(_ text: String) async -> Platform.Speech.Spoken {
        lines.append(text)
        onSpeak(text)
        guard result == .heard else { return result }
        overlap?.speaking = true
        overlap?.check()
        defer {
            overlap?.check()
            overlap?.speaking = false
        }
        if holds {
            return await withCheckedContinuation { waiting = $0 }
        }
        if takesTime {
            for _ in 0 ..< 50 {
                await Task.yield()
                overlap?.check()
            }
        }
        return .heard
    }

    /// The line ends by itself.
    func finish() {
        waiting?.resume(returning: .heard)
        waiting = nil
    }

    func stop() {
        stops += 1
        waiting?.resume(returning: .stopped)
        waiting = nil
    }
}

/// An ear the test speaks into: each word extends the utterance so far. Closed, it hears nothing.
@MainActor
private final class TalkingEar: Flows.Listening {
    private(set) var listens = 0
    var overlap: Overlap?
    private var continuation: AsyncStream<Flows.Heard>.Continuation?
    private var spoken: [String] = []

    var isOpen: Bool {
        continuation != nil
    }

    func listen() -> AsyncStream<Flows.Heard> {
        listens += 1
        spoken = []
        let (stream, continuation) = AsyncStream.makeStream(of: Flows.Heard.self)
        self.continuation = continuation
        overlap?.listening = true
        overlap?.check()
        return stream
    }

    func finish() {
        continuation?.yield(.ended)
        continuation?.finish()
        continuation = nil
        overlap?.listening = false
    }

    func stop() {
        continuation?.finish()
        continuation = nil
        overlap?.listening = false
    }

    func word(_ text: String) {
        spoken.append(text)
        continuation?.yield(.partial(spoken))
    }

    func say(_ event: Flows.Heard) {
        continuation?.yield(event)
    }
}

/// A first run with an ear, Retro's voice and a reflect door the test controls.
@MainActor
@Observable
private final class VoicedFirstRun: Flows.FirstRun {
    let questions = Flows.FirstRunQuestion.core
    var answeredKeys: Set<Flows.QuestionKey> = []
    @ObservationIgnored let ear = TalkingEar()
    @ObservationIgnored let speaker = SpyVoice()
    @ObservationIgnored var refused = false
    @ObservationIgnored var reflection: () async -> String? = { "you're in london. got it." }
    @ObservationIgnored private(set) var sent: [Sent] = []
    @ObservationIgnored private(set) var reflected: [ReflectCall] = []

    var voice: (any Platform.Speech.Speaking)? {
        speaker
    }

    var voiceRefused: Bool {
        refused
    }

    func listening(for _: Flows.QuestionKey) -> (any Flows.Listening)? {
        ear
    }

    func reflect(question: String, answer: String) async -> String? {
        reflected.append(ReflectCall(question: question, answer: answer))
        return await reflection()
    }

    func answer(_ key: Flows.QuestionKey, text: String, given: Flows.FirstRunQuestion.Given) async -> Flows.AnswerOutcome {
        sent.append(Sent(key: key, text: text, given: given))
        answeredKeys.insert(key)
        return .saved
    }

    func finishQuestions() async {}
}
