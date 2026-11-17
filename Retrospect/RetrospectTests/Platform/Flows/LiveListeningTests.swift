import Foundation
@testable import Retrospect
import Testing

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct LiveListeningTests {
    @MainActor
    private final class Heard {
        var events: [Flows.Heard] = []
        var finished = false

        func collect(_ stream: AsyncStream<Flows.Heard>) async {
            for await event in stream {
                events.append(event)
            }
            finished = true
        }
    }

    private func settle(_ condition: () -> Bool) async {
        for _ in 0 ..< 5000 where !condition() {
            await Task.yield()
        }
        #expect(condition())
    }

    @Test("a quiet after speech ends the answer and sends it, with no hint and no done")
    func quietEndsAnswer() async {
        let recognizer = ScriptedRecognizer()
        let clock = TestClock()
        let log = Platform.Log.Recorder()
        let ear = LiveListening(recognizer: recognizer, clock: clock, log: log)
        let heard = Heard()
        let stream = ear.listen()
        let task = Task { await heard.collect(stream) }
        await settle { recognizer.starts == 1 }
        recognizer.say(.partial(words: ["the"], final: false))
        await settle { heard.events.count == 1 && clock.pendingSleeps == 1 }
        clock.advance(by: .seconds(1))
        recognizer.say(.partial(words: ["the", "investor"], final: true))
        await settle { heard.events.count == 2 && clock.pendingSleeps == 1 }
        // just short of the quiet these words earn (no full stop: the open window): still listening
        clock.advance(by: VoiceTiming.acceptAfterOpen - .milliseconds(100))
        for _ in 0 ..< 100 {
            await Task.yield()
        }
        #expect(recognizer.finishes == 0)
        #expect(!heard.finished)
        // the quiet runs out: the answer ends (audio drained, then ended)
        clock.advance(by: .milliseconds(100))
        await settle { recognizer.finishes == 1 && clock.pendingSleeps == 1 }
        clock.advance(by: VoiceTiming.finalResultWait)
        await task.value
        #expect(heard.events == [.partial(["the"]), .partial(["the", "investor"]), .ended])
        #expect(recognizer.stops == 1)
        #expect(log.events == [.listening(.started), .listening(.ended)])
        #expect(ContentCheck.values(in: log.events).isEmpty)
    }

    @Test("silence before any word never ends the answer")
    func silenceNeverEnds() async {
        let recognizer = ScriptedRecognizer()
        let clock = TestClock()
        let ear = LiveListening(recognizer: recognizer, clock: clock)
        let stream = ear.listen()
        let heard = Heard()
        let task = Task { await heard.collect(stream) }
        await settle { recognizer.starts == 1 }
        clock.advance(by: .seconds(30))
        for _ in 0 ..< 100 {
            await Task.yield()
        }
        #expect(recognizer.finishes == 0)
        #expect(heard.events.isEmpty)
        ear.stop()
        await task.value
    }

    @Test("the level follows the recogniser while the mic is open, and is nil before")
    func level() async {
        let recognizer = ScriptedRecognizer()
        let ear = LiveListening(recognizer: recognizer)
        #expect(ear.level == nil)
        let stream = ear.listen()
        let task = Task { for await _ in stream {} }
        await settle { recognizer.starts == 1 }
        recognizer.level = 0.6
        #expect(ear.level == 0.6)
        ear.stop()
        await task.value
        #expect(ear.level == nil)
    }

    @Test("Done ends the answer with its words before the quiet hint")
    func doneEndsAnswer() async {
        let recognizer = ScriptedRecognizer()
        let ear = LiveListening(recognizer: recognizer)
        let heard = Heard()
        let stream = ear.listen()
        let task = Task { await heard.collect(stream) }
        await settle { recognizer.starts == 1 }
        recognizer.say(.partial(words: ["hello"], final: false))
        await settle { heard.events.count == 1 }
        ear.finish()
        await task.value
        #expect(heard.events == [.partial(["hello"]), .ended])
        #expect(recognizer.stops == 1)
    }

    @Test("Done drains audio and accepts the last words before sending the final result")
    func doneWaitsForFinalWords() async {
        let recognizer = ScriptedRecognizer()
        let clock = TestClock()
        let ear = LiveListening(recognizer: recognizer, clock: clock)
        let heard = Heard()
        let stream = ear.listen()
        let task = Task { await heard.collect(stream) }
        await settle { recognizer.starts == 1 }
        recognizer.say(.partial(words: ["last"], final: false))
        await settle { heard.events.count == 1 }
        ear.finish()
        #expect(recognizer.finishes == 1)
        #expect(recognizer.stops == 0)
        recognizer.say(.partial(words: ["last", "word"], final: false))
        await settle { heard.events.count == 2 }
        #expect(!heard.events.contains(.ended))
        recognizer.say(.partial(words: ["last", "word."], final: true))
        await task.value
        #expect(heard.events == [.partial(["last"]), .partial(["last", "word"]), .partial(["last", "word."]), .ended])
        #expect(recognizer.stops == 1)
    }

    @Test("Done has a bounded drain when no final result arrives")
    func doneDrainDeadline() async {
        let recognizer = ScriptedRecognizer()
        let clock = TestClock()
        let ear = LiveListening(recognizer: recognizer, clock: clock)
        let heard = Heard()
        let stream = ear.listen()
        let task = Task { await heard.collect(stream) }
        await settle { recognizer.starts == 1 }
        recognizer.say(.partial(words: ["hello"], final: false))
        await settle { heard.events.count == 1 && clock.pendingSleeps == 1 }
        ear.finish()
        await settle { clock.pendingSleeps == 1 }
        clock.advance(by: .seconds(1))
        await task.value
        #expect(heard.events == [.partial(["hello"]), .ended])
    }

    @Test("leaving during the final drain cancels it without sending; repeated Done drains once")
    func stopWhileDraining() async {
        let recognizer = ScriptedRecognizer()
        let clock = TestClock()
        let ear = LiveListening(recognizer: recognizer, clock: clock)
        let heard = Heard()
        let stream = ear.listen()
        let task = Task { await heard.collect(stream) }
        await settle { recognizer.starts == 1 }
        recognizer.say(.partial(words: ["hello"], final: false))
        await settle { heard.events.count == 1 }
        ear.finish()
        ear.finish()
        #expect(recognizer.finishes == 1)
        ear.stop()
        clock.advance(by: .seconds(1))
        await task.value
        #expect(heard.events == [.partial(["hello"])])
        await settle { clock.heldSleeps == 0 }
    }

    @Test("more words restart the quiet")
    func speakingAgainResetsQuiet() async {
        let recognizer = ScriptedRecognizer()
        let clock = TestClock()
        let ear = LiveListening(recognizer: recognizer, clock: clock)
        let heard = Heard()
        let stream = ear.listen()
        let task = Task { await heard.collect(stream) }
        await settle { recognizer.starts == 1 }
        recognizer.say(.partial(words: ["hello"], final: false))
        await settle { heard.events.count == 1 && clock.pendingSleeps == 1 }
        clock.advance(by: VoiceTiming.acceptAfterOpen - .milliseconds(100))
        recognizer.say(.partial(words: ["hello", "again"], final: false))
        await settle { heard.events.count == 2 && clock.pendingSleeps == 1 }
        clock.advance(by: VoiceTiming.acceptAfterOpen - .milliseconds(100))
        for _ in 0 ..< 100 {
            await Task.yield()
        }
        #expect(recognizer.finishes == 0)
        clock.advance(by: .milliseconds(100))
        await settle { recognizer.finishes == 1 && clock.pendingSleeps == 1 }
        clock.advance(by: VoiceTiming.finalResultWait)
        await task.value
        #expect(heard.events == [.partial(["hello"]), .partial(["hello", "again"]), .ended])
    }

    @Test("refused access finishes without ended or starting an engine, and never asks again")
    func refused() async {
        let recognizer = ScriptedRecognizer()
        recognizer.access = .denied
        let ear = LiveListening(recognizer: recognizer)
        let heard = Heard()
        await heard.collect(ear.listen())
        #expect(heard.events.isEmpty)
        #expect(recognizer.stops == 0)
        #expect(recognizer.starts == 0)
        #expect(ear.availability == .unavailable)
        await heard.collect(ear.listen())
        #expect(recognizer.requests == 1)
    }

    @Test("a second listen stops the first; stopping cancels the quiet timer")
    func stopAndReplace() async {
        let recognizer = ScriptedRecognizer()
        let clock = TestClock()
        let ear = LiveListening(recognizer: recognizer, clock: clock)
        let first = Heard()
        let stream = ear.listen()
        let task = Task { await first.collect(stream) }
        await settle { recognizer.starts == 1 }
        recognizer.say(.partial(words: ["hello"], final: false))
        await settle { first.events.count == 1 && clock.pendingSleeps == 1 }
        let secondStream = ear.listen()
        await task.value
        #expect(recognizer.stops == 1)
        await settle { recognizer.starts == 2 }
        ear.stop()
        let second = Heard()
        await second.collect(secondStream)
        clock.advance(by: .seconds(10))
        #expect(first.events == [.partial(["hello"])])
        #expect(second.events.isEmpty)
        #expect(recognizer.stops == 2)
        await settle { clock.heldSleeps == 0 }
    }

    @Test("silence stays open; an interruption keeps a spoken answer without sending")
    func silenceAndInterruption() async {
        let recognizer = ScriptedRecognizer()
        let clock = TestClock()
        let ear = LiveListening(recognizer: recognizer, clock: clock)
        let heard = Heard()
        let stream = ear.listen()
        let task = Task { await heard.collect(stream) }
        await settle { recognizer.starts == 1 }
        clock.advance(by: .seconds(10))
        recognizer.say(.ended)
        for _ in 0 ..< 100 {
            await Task.yield()
        }
        #expect(!heard.finished)
        #expect(heard.events.isEmpty)
        recognizer.say(.partial(words: ["hello"], final: false))
        recognizer.say(.ended)
        await task.value
        #expect(heard.events == [.partial(["hello"]), .timedOut(["hello"])])
    }

    @Test("an unavailable recognizer never asks access or starts")
    func unavailable() async {
        let recognizer = ScriptedRecognizer()
        recognizer.availability = .unavailable
        let ear = LiveListening(recognizer: recognizer)
        let heard = Heard()
        await heard.collect(ear.listen())
        #expect(heard.events.isEmpty)
        #expect(recognizer.requests == 0)
        #expect(recognizer.starts == 0)
    }

    // MARK: WK.onboarding-voice: the quiet depends on the words

    /// Speaks `words`, then lets `quiet` pass on the injected clock; returns whether the answer ended.
    private func quietEnds(after words: [String], quiet: Duration, level: Double = 0) async -> Bool {
        let recognizer = ScriptedRecognizer()
        recognizer.level = level
        let clock = TestClock()
        let ear = LiveListening(recognizer: recognizer, clock: clock)
        let heard = Heard()
        let stream = ear.listen()
        let task = Task { await heard.collect(stream) }
        await settle { recognizer.starts == 1 }
        recognizer.say(.partial(words: words, final: false))
        await settle { heard.events.count == 1 && clock.pendingSleeps == 1 }
        clock.advance(by: quiet)
        for _ in 0 ..< 200 {
            await Task.yield()
        }
        let ended = recognizer.finishes == 1
        ear.stop()
        await task.value
        return ended
    }

    private let almost: Duration = .milliseconds(50)

    @Test("F365: after a finished sentence the answer is taken quickly; without a full stop it waits a little longer")
    func finishedSentenceIsQuick() async {
        #expect(await !quietEnds(after: ["i'm", "in", "london."], quiet: VoiceTiming.acceptAfterQuiet - almost))
        #expect(await quietEnds(after: ["i'm", "in", "london."], quiet: VoiceTiming.acceptAfterQuiet))
        #expect(await !quietEnds(after: ["i'm", "in", "london"], quiet: VoiceTiming.acceptAfterQuiet))
        #expect(await quietEnds(after: ["i'm", "in", "london"], quiet: VoiceTiming.acceptAfterOpen))
        #expect(VoiceTiming.acceptAfterQuiet <= .seconds(1), "F371: no fixed 5 s timer; a finished sentence is taken within a second")
    }

    @Test("F371: a transcript the recogniser is still revising never gets the shortest window; a model can replace the rules at the seam")
    func turnEndingSeam() async {
        let rules = Platform.Speech.RuleTurnEnding()
        #expect(rules.quiet(after: ["i'm", "in", "london."], stable: true) == VoiceTiming.acceptAfterQuiet)
        #expect(rules.quiet(after: ["i'm", "in", "london."], stable: false) == VoiceTiming.acceptAfterOpen)
        #expect(rules.quiet(after: ["london", "and"], stable: false) == VoiceTiming.graceAfterUnfinished)
        // the ear asks the seam: a stand-in "model" that calls every turn finished after 100 ms
        struct Eager: Platform.Speech.TurnEnding {
            func quiet(after _: [String], stable _: Bool) -> Duration { .milliseconds(100) }
        }
        let recognizer = ScriptedRecognizer()
        let clock = TestClock()
        let ear = LiveListening(recognizer: recognizer, clock: clock, turnEnding: Eager())
        let heard = Heard()
        let stream = ear.listen()
        let task = Task { await heard.collect(stream) }
        await settle { recognizer.starts == 1 }
        recognizer.say(.partial(words: ["london", "and"], final: false))
        await settle { heard.events.count == 1 && clock.pendingSleeps == 1 }
        clock.advance(by: .milliseconds(100))
        await settle { recognizer.finishes == 1 }
        ear.stop()
        await task.value
    }

    @Test("F371: the recogniser going back over its earlier words makes the turn wait the base window, not the short one")
    func revisedWordsWaitLonger() async {
        let recognizer = ScriptedRecognizer()
        let clock = TestClock()
        let ear = LiveListening(recognizer: recognizer, clock: clock)
        let heard = Heard()
        let stream = ear.listen()
        let task = Task { await heard.collect(stream) }
        await settle { recognizer.starts == 1 }
        recognizer.say(.partial(words: ["i'm", "in", "lending"], final: false))
        await settle { heard.events.count == 1 && clock.pendingSleeps == 1 }
        recognizer.say(.partial(words: ["i'm", "in", "london."], final: false))
        await settle { heard.events.count == 2 && clock.pendingSleeps == 1 }
        // only the last word was refined: still stable, the short window
        clock.advance(by: VoiceTiming.acceptAfterQuiet)
        await settle { recognizer.finishes == 1 }
        ear.stop()
        await task.value

        let second = ScriptedRecognizer()
        let ear2 = LiveListening(recognizer: second, clock: clock)
        let heard2 = Heard()
        let stream2 = ear2.listen()
        let task2 = Task { await heard2.collect(stream2) }
        await settle { second.starts == 1 }
        second.say(.partial(words: ["i", "mean", "london"], final: false))
        await settle { heard2.events.count == 1 && clock.pendingSleeps == 1 }
        second.say(.partial(words: ["i'm", "in", "london."], final: false))
        await settle { heard2.events.count == 2 && clock.pendingSleeps == 1 }
        clock.advance(by: VoiceTiming.acceptAfterQuiet)
        for _ in 0 ..< 200 {
            await Task.yield()
        }
        #expect(second.finishes == 0, "earlier words were rewritten: not the short window")
        clock.advance(by: VoiceTiming.acceptAfterOpen - VoiceTiming.acceptAfterQuiet)
        await settle { second.finishes == 1 }
        ear2.stop()
        await task2.value
    }

    @Test("F365: mid-thought is never cut off: after filler, a joining word or a comma the grace is longer")
    func unfinishedGetsGrace() async {
        #expect(await !quietEnds(after: ["i'm", "in", "um"], quiet: VoiceTiming.acceptAfterOpen))
        #expect(await quietEnds(after: ["i'm", "in", "um"], quiet: VoiceTiming.graceAfterUnfinished))
        #expect(await !quietEnds(after: ["london", "and"], quiet: VoiceTiming.graceAfterUnfinished - almost))
        #expect(await quietEnds(after: ["london", "and"], quiet: VoiceTiming.graceAfterUnfinished))
        #expect(await !quietEnds(after: ["well,"], quiet: VoiceTiming.acceptAfterOpen))
    }

    @Test("\"hold on\" waits longest; a command alone is quick")
    func holdOnAndCommands() async {
        #expect(await !quietEnds(after: ["hold", "on"], quiet: VoiceTiming.graceAfterHoldOn - almost))
        #expect(await quietEnds(after: ["hold", "on"], quiet: VoiceTiming.graceAfterHoldOn))
        #expect(await !quietEnds(after: ["skip"], quiet: VoiceTiming.commandQuiet - almost))
        #expect(await quietEnds(after: ["skip"], quiet: VoiceTiming.commandQuiet))
    }

    @Test("F365: still making sound when the quiet runs out (a word not yet recognised): the answer waits, but never past the cap")
    func soundHoldsTheAnswerOpen() async {
        let loud = VoiceTiming.stillTalkingLevel + 0.2
        #expect(await !quietEnds(after: ["i'm", "in", "london."], quiet: VoiceTiming.acceptAfterQuiet, level: loud))
        #expect(await !quietEnds(after: ["i'm", "in", "london."], quiet: VoiceTiming.acceptAfterQuiet + VoiceTiming.stillTalkingLongest - almost, level: loud))
        // a noisy room never holds it open for good
        let recognizer = ScriptedRecognizer()
        recognizer.level = loud
        let clock = TestClock()
        let ear = LiveListening(recognizer: recognizer, clock: clock)
        let heard = Heard()
        let stream = ear.listen()
        let task = Task { await heard.collect(stream) }
        await settle { recognizer.starts == 1 }
        recognizer.say(.partial(words: ["london."], final: false))
        await settle { heard.events.count == 1 && clock.pendingSleeps == 1 }
        clock.advance(by: VoiceTiming.acceptAfterQuiet)
        var slices = 0
        while recognizer.finishes == 0, slices < 40 {
            await settle { clock.pendingSleeps == 1 || recognizer.finishes == 1 }
            clock.advance(by: VoiceTiming.stillTalkingSlice)
            slices += 1
        }
        #expect(recognizer.finishes == 1)
        #expect(VoiceTiming.stillTalkingSlice * slices <= VoiceTiming.stillTalkingLongest + VoiceTiming.stillTalkingSlice * 2)
        ear.stop()
        await task.value
        // and the moment it goes quiet, the answer is taken
        #expect(await quietEnds(after: ["london."], quiet: VoiceTiming.acceptAfterQuiet, level: VoiceTiming.stillTalkingLevel / 2))
    }

    @Test("noise: the same words again never restart the quiet")
    func sameWordsAreNoise() async {
        let recognizer = ScriptedRecognizer()
        let clock = TestClock()
        let ear = LiveListening(recognizer: recognizer, clock: clock)
        let heard = Heard()
        let stream = ear.listen()
        let task = Task { await heard.collect(stream) }
        await settle { recognizer.starts == 1 }
        recognizer.say(.partial(words: ["london."], final: false))
        await settle { heard.events.count == 1 && clock.pendingSleeps == 1 }
        clock.advance(by: VoiceTiming.acceptAfterQuiet - .milliseconds(200))
        // a hum re-read as the same words: no new event, and the quiet keeps counting
        recognizer.say(.partial(words: ["london."], final: false))
        for _ in 0 ..< 100 {
            await Task.yield()
        }
        #expect(heard.events.count == 1)
        clock.advance(by: .milliseconds(200))
        await settle { recognizer.finishes == 1 }
        ear.stop()
        await task.value
    }
}
