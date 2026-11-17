import Foundation
@testable import Retrospect
import Testing

/// Review PR #417 M3: the recogniser puts a full stop at a pause, and a finished-looking sentence ends the turn after
/// 0.8 s. When that was too soon ("I moved to London." … "and then…"), nothing he says next may be lost: the ear
/// opens again the moment the answer is accepted, Retro stays quiet for a floor, and words heard before Retro speaks
/// carry on the same answer (the reflection for half an answer is held back).
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct QuestionsAfterthoughtTests {
    private let first = Flows.FirstRunQuestion.core[0].text
    private let second = Flows.FirstRunQuestion.core[1].text

    private func open(_ data: VoicedFirstRun, clock: TestClock) async -> QuestionsModel {
        let model = QuestionsModel(data: data)
        model.clock = clock
        model.earTail = .zero
        await model.appear()
        await until { model.phase == .listening && data.ear.isOpen }
        return model
    }

    /// An answer accepted: sent, and the ear open again for the afterthought.
    private func accept(_ words: String, on data: VoicedFirstRun, sends: Int) async {
        let listens = data.ear.listens
        data.ear.word(words)
        data.ear.say(.ended)
        await until { data.sent.count == sends && data.ear.listens == listens + 1 && data.ear.isOpen }
        await settle()
    }

    @Test("he goes on talking after the turn ended early: the reflection is held, the words join the same answer, nothing is lost")
    func carriesOn() async {
        let data = VoicedFirstRun()
        let clock = TestClock()
        let model = await open(data, clock: clock)
        await accept("i moved to london.", on: data, sends: 1)
        #expect(model.composer == .thinking, "the bar still reads thinking while the ear is open again")
        // within the quiet floor he goes on
        data.ear.word("and then berlin.")
        await settle()
        clock.advance(by: VoiceTiming.afterthoughtFloor)
        await until { model.composer == .listening && model.heardText == "i moved to london. and then berlin." }
        #expect(model.phase == .listening)
        #expect(data.speaker.lines == [first], "Retro did not speak over him: no reflection, no \"mm.\"")
        #expect(model.question?.key == .namePlace, "and the page did not move on")
        // the carried-on answer ends: the whole answer is sent again and replaces the first
        let listens = data.ear.listens
        data.ear.say(.ended)
        await until { data.sent.count == 2 && data.ear.listens == listens + 1 }
        await settle()
        clock.advance(by: VoiceTiming.afterthoughtFloor)
        await until { model.question?.key == .workingOn && model.phase == .listening }
        #expect(data.sent == [
            VoiceSent(key: .namePlace, text: "i moved to london.", given: .voice),
            VoiceSent(key: .namePlace, text: "i moved to london. and then berlin.", given: .voice),
        ])
        #expect(data.reflected.last?.answer == "i moved to london. and then berlin.", "the reflection is of the whole answer")
        #expect(data.speaker.lines == [first, "you're in london. got it.", second])
        #expect(model.answer == nil || model.question?.key == .workingOn)
    }

    @Test("nothing more said: Retro waits out the floor with the ear open, then closes it and speaks; never both at once")
    func quietFloorThenSpeaks() async {
        let data = VoicedFirstRun()
        let both = Overlap()
        data.speaker.overlap = both
        data.ear.overlap = both
        data.speaker.takesTime = true
        let clock = TestClock()
        let model = await open(data, clock: clock)
        await accept("i'm in london.", on: data, sends: 1)
        clock.advance(by: VoiceTiming.afterthoughtFloor - .milliseconds(1))
        await settle()
        #expect(data.speaker.lines == [first], "quiet until the floor is up")
        #expect(data.ear.isOpen)
        clock.advance(by: .milliseconds(1))
        await until { model.question?.key == .workingOn && model.phase == .listening && data.ear.isOpen }
        #expect(data.speaker.lines == [first, "you're in london. got it.", second])
        #expect(data.sent.count == 1)
        #expect(both.violations == 0, "the afterthought ear was closed before Retro spoke")
    }

    @Test("a voice at the mic but no words yet: Retro waits a little longer; the words then carry on. A noisy room never holds it past the cap")
    func soundHoldsRetroBack() async {
        let data = VoicedFirstRun()
        let clock = TestClock()
        let model = await open(data, clock: clock)
        await accept("i'm in london.", on: data, sends: 1)
        data.ear.loud = VoiceTiming.stillTalkingLevel + 0.3
        clock.advance(by: VoiceTiming.afterthoughtFloor)
        await settle()
        #expect(data.speaker.lines == [first], "someone is making sound: not yet")
        data.ear.word("well, near it.")
        await settle()
        clock.advance(by: VoiceTiming.afterthoughtSlice)
        await until { model.composer == .listening && model.heardText == "i'm in london. well, near it." }
        #expect(data.speaker.lines == [first])

        // a room that is just loud: after the cap Retro speaks anyway
        let noisy = VoicedFirstRun()
        let other = TestClock()
        let page = await open(noisy, clock: other)
        await accept("i'm in london.", on: noisy, sends: 1)
        noisy.ear.loud = 0.9
        other.advance(by: VoiceTiming.afterthoughtFloor)
        var slices = 0
        while noisy.speaker.lines.count == 1, slices < 20 {
            await settle()
            other.advance(by: VoiceTiming.afterthoughtSlice)
            slices += 1
        }
        await until { page.question?.key == .workingOn }
        // about (1.5 s - 0.4 s) / 150 ms = 8 slices; the loop here may run one or two past the moment Retro speaks
        #expect(slices >= 7 && slices <= 10, "\(slices) slices")
        #expect(noisy.speaker.lines.count >= 2, "Retro spoke in the end")
        #expect(noisy.sent.count == 1)
    }

    @Test("the reflection slow and he is talking again: no \"mm.\" over him")
    func noAcknowledgementOverHim() async {
        let data = VoicedFirstRun()
        data.reflection = {
            try? await Task.sleep(for: .seconds(3600))
            return "too late"
        }
        let clock = TestClock()
        let model = await open(data, clock: clock)
        await accept("i'm in london.", on: data, sends: 1)
        data.ear.word("actually, lisbon.")
        await settle()
        clock.advance(by: VoiceTiming.acknowledgeAfter)
        await settle()
        #expect(data.speaker.lines == [first], "he went on: Retro makes no sound")
        clock.advance(by: VoiceTiming.reflectTimeout)
        await until { model.composer == .listening && model.heardText == "i'm in london. actually, lisbon." }
        #expect(data.speaker.lines == [first])
    }

    @Test("N1: the app leaving the foreground, or being covered, while the bar reads thinking closes the afterthought ear at once", arguments: [false, true])
    func backgroundClosesTheEar(inactive: Bool) async {
        let data = VoicedFirstRun()
        data.reflection = {
            try? await Task.sleep(for: .seconds(3600))
            return "too late"
        }
        let clock = TestClock()
        let model = await open(data, clock: clock)
        await accept("i'm in london.", on: data, sends: 1)
        #expect(model.composer == .thinking && data.ear.isOpen)
        model.sceneLeft(inactive: inactive)
        #expect(!data.ear.isOpen, "the mic is never left on behind the home screen")
        #expect(data.speaker.rests == 1, "and the audio session is let go")
        // nothing said into a closed ear can come back as an answer
        data.ear.word("something said in the background")
        await settle()
        clock.advance(by: VoiceTiming.afterthoughtLongest)
        await settle()
        #expect(model.composer == .thinking)
        #expect(data.ear.listens == 2, "and nothing listens again by itself")
        #expect(data.sent == [VoiceSent(key: .namePlace, text: "i'm in london.", given: .voice)], "the answer already sent is kept")
    }

    @Test("N1: stopping Retro's voice during the afterthought closes the ear too, whatever is called after it")
    func stopVoiceClosesTheEar() async {
        let data = VoicedFirstRun()
        // the reflection is still being written, so the turn stays in the afterthought while this is checked
        data.reflection = {
            try? await Task.sleep(for: .seconds(3600))
            return "too late"
        }
        let clock = TestClock()
        let model = await open(data, clock: clock)
        await accept("i'm in london.", on: data, sends: 1)
        #expect(data.ear.isOpen)
        model.stopVoice()
        #expect(!data.ear.isOpen)
        model.closeAfterthought()
        model.stopVoice()
        #expect(!data.ear.isOpen)
        data.ear.word("more")
        clock.advance(by: VoiceTiming.afterthoughtLongest)
        await settle()
        #expect(model.composer == .thinking, "words after the stop do not carry the answer on")
        #expect(data.ear.listens == 2, "and nothing listens again by itself")
    }

    @Test("leaving the page during the afterthought closes the ear and keeps the answer that was sent")
    func leavingClosesIt() async {
        let data = VoicedFirstRun()
        let clock = TestClock()
        let model = await open(data, clock: clock)
        await accept("i'm in london.", on: data, sends: 1)
        model.disappear()
        #expect(!data.ear.isOpen)
        #expect(data.sent == [VoiceSent(key: .namePlace, text: "i'm in london.", given: .voice)])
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
