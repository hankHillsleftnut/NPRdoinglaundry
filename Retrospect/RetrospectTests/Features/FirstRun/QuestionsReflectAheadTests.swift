import Foundation
@testable import Retrospect
import Testing

/// F365 (founder, 16 Nov, on his phone): "The amount of time it takes for me to get a response voice-wise, in the
/// onboarding, not great." The reflection is written ahead, while the ear is still deciding the answer is over; its
/// audio is asked for as soon as its text exists; and "mm." fills the gap when it is still slow.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct QuestionsReflectAheadTests {
    private let first = Flows.FirstRunQuestion.core[0].text
    private let second = Flows.FirstRunQuestion.core[1].text

    private func open(_ data: VoicedFirstRun, clock: TestClock) async -> QuestionsModel {
        let model = QuestionsModel(data: data)
        model.clock = clock
        model.earTail = .zero
        model.ahead.afterthought = .zero
        await model.appear()
        await until { model.phase == .listening && data.ear.isOpen }
        return model
    }

    /// The words, then the pause that makes a thinking pause of them.
    private func say(_ words: [String], then clock: TestClock, on data: VoicedFirstRun, model: QuestionsModel) async {
        for word in words {
            data.ear.word(word)
        }
        let all = words.joined(separator: " ")
        await until { model.heardText.hasSuffix(all) }
        await settle()
        clock.advance(by: VoiceTiming.pauseNoticed)
        await settle()
    }

    @Test("a finished-looking answer's reflection is written, and its audio asked for, before the ear accepts it; the accepted answer uses it")
    func writtenAhead() async {
        let data = VoicedFirstRun()
        let clock = TestClock()
        let model = await open(data, clock: clock)
        await say(["i'm in", "london."], then: clock, on: data, model: model)
        await until { data.speaker.warmed.count == 1 }
        #expect(data.reflected == [ReflectCall(question: first, answer: "i'm in london.")], "asked while still listening")
        #expect(data.speaker.warmed == ["you're in london. got it."], "the voice is asked for the line the moment it is written")
        #expect(model.composer == .listening && data.sent.isEmpty, "the answer is not taken early: only the reflection is")
        data.ear.say(.ended)
        await until { model.question?.key == .workingOn && model.phase == .listening }
        #expect(data.sent == [VoiceSent(key: .namePlace, text: "i'm in london.", given: .voice)])
        #expect(data.reflected.count == 1, "not written a second time")
        #expect(data.speaker.lines == [first, "you're in london. got it.", second], "and no acknowledgement was needed")
    }

    @Test("mid-thought nothing is written ahead; the person going on gets a new line; at most two are written ahead per question")
    func onlyWhenItLooksFinished() async {
        let data = VoicedFirstRun()
        let clock = TestClock()
        let model = await open(data, clock: clock)
        await say(["i'm in london", "and"], then: clock, on: data, model: model)
        #expect(data.reflected.isEmpty, "\"and\" is not the end of an answer")
        await say(["paris."], then: clock, on: data, model: model)
        await until { data.reflected.count == 1 }
        #expect(data.reflected.last?.answer == "i'm in london and paris.")
        await say(["mostly."], then: clock, on: data, model: model)
        await until { data.reflected.count == 2 }
        await say(["these days."], then: clock, on: data, model: model)
        #expect(data.reflected.count == 2, "the cap: a rambling answer does not make a model call per pause")
        data.ear.say(.ended)
        await until { model.question?.key == .workingOn }
        #expect(data.reflected.count == 3, "the accepted words differ from what was written ahead, so the line is written for them")
        #expect(data.reflected.last?.answer == "i'm in london and paris. mostly. these days.")
    }

    @Test("a command is never reflected ahead, and typing drops what was written ahead")
    func commandsAndTyping() async {
        let data = VoicedFirstRun()
        let clock = TestClock()
        let model = await open(data, clock: clock)
        await say(["skip"], then: clock, on: data, model: model)
        #expect(data.reflected.isEmpty)
        data.ear.say(.ended)
        await until { model.question?.key == .workingOn && model.phase == .listening && data.ear.isOpen }
        await say(["retrospect."], then: clock, on: data, model: model)
        await until { data.reflected.count == 1 }
        model.typeInstead()
        await model.send("something else")
        #expect(data.sent.last == VoiceSent(key: .workingOn, text: "something else", given: .typed))
        #expect(data.reflected.count == 1, "a typed answer is not reflected")
    }

    @Test("the reflection slow after the answer is accepted: \"mm.\" at 400 ms, then the line; fast, no \"mm.\"")
    func acknowledgesWhenSlow() async {
        let data = VoicedFirstRun()
        let gate = ReflectionGate()
        data.reflection = {
            await gate.wait()
            return "the bay area. noted."
        }
        let clock = TestClock()
        let model = await open(data, clock: clock)
        data.ear.word("the bay area.")
        data.ear.say(.ended)
        await until { !data.reflected.isEmpty }
        await settle()
        clock.advance(by: VoiceTiming.acknowledgeAfter - .milliseconds(1))
        await settle()
        #expect(data.speaker.lines == [first], "not yet")
        clock.advance(by: .milliseconds(1))
        await until { data.speaker.lines.count == 2 }
        #expect(data.speaker.lines == [first, VoiceRules.acknowledgeLine])
        #expect(model.question?.key == .namePlace)
        await gate.open()
        await until { model.question?.key == .workingOn && model.phase == .listening }
        #expect(data.speaker.lines == [first, VoiceRules.acknowledgeLine, "the bay area. noted.", second])
        #expect(VoiceRules.spokenLines.contains(VoiceRules.acknowledgeLine), "its audio is fetched ahead with the questions")
    }

    @Test("the timing log carries numbers and fixed labels only")
    func timingLogHasNoWords() async {
        Platform.Speech.TimingLog.recent = []
        let data = VoicedFirstRun()
        let clock = TestClock()
        let model = await open(data, clock: clock)
        data.ear.word("i'm in london.")
        data.ear.say(.ended)
        await until { model.question?.key == .workingOn }
        let marks = Platform.Speech.TimingLog.recent
        #expect(marks.map(\.step).contains(.quiet) && marks.map(\.step).contains(.written) && marks.map(\.step).contains(.whole))
        #expect(marks.allSatisfy { $0.ms >= 0 && !$0.note.contains("london") })
    }

    private func until(_ condition: () -> Bool) async {
        for _ in 0 ..< 20000 where !condition() {
            await Task.yield()
        }
    }

    private func settle() async {
        for _ in 0 ..< 300 {
            await Task.yield()
        }
    }
}

/// Holds a reflection until the test lets it go.
private actor ReflectionGate {
    private var isOpen = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        if isOpen {
            return
        }
        await withCheckedContinuation { waiting.append($0) }
    }

    func open() {
        isOpen = true
        waiting.forEach { $0.resume() }
        waiting = []
    }
}
