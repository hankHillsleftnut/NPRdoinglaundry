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

    @Test("five quiet seconds after speech end the answer and send it, with no hint and no done")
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
        // four seconds of quiet (five since the first word, four since the last): still listening
        clock.advance(by: .seconds(4))
        for _ in 0 ..< 100 {
            await Task.yield()
        }
        #expect(recognizer.finishes == 0)
        #expect(!heard.finished)
        // the fifth quiet second: the answer ends (audio drained, then ended)
        clock.advance(by: .seconds(1))
        await settle { recognizer.finishes == 1 && clock.pendingSleeps == 1 }
        clock.advance(by: .milliseconds(500))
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

    @Test("more words restart the five seconds")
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
        clock.advance(by: .seconds(4))
        recognizer.say(.partial(words: ["hello", "again"], final: false))
        await settle { heard.events.count == 2 && clock.pendingSleeps == 1 }
        clock.advance(by: .seconds(4))
        for _ in 0 ..< 100 {
            await Task.yield()
        }
        #expect(recognizer.finishes == 0)
        clock.advance(by: .seconds(1))
        await settle { recognizer.finishes == 1 && clock.pendingSleeps == 1 }
        clock.advance(by: .milliseconds(500))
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

    /// Speaks `words`, then lets `seconds` of quiet pass on the injected clock; returns whether the answer ended.
    private func quietEnds(after words: [String], seconds: Int) async -> Bool {
        let recognizer = ScriptedRecognizer()
        let clock = TestClock()
        let ear = LiveListening(recognizer: recognizer, clock: clock)
        let heard = Heard()
        let stream = ear.listen()
        let task = Task { await heard.collect(stream) }
        await settle { recognizer.starts == 1 }
        recognizer.say(.partial(words: words, final: false))
        await settle { heard.events.count == 1 && clock.pendingSleeps == 1 }
        clock.advance(by: .seconds(seconds))
        for _ in 0 ..< 200 {
            await Task.yield()
        }
        let ended = recognizer.finishes == 1
        ear.stop()
        await task.value
        return ended
    }

    @Test("after a finished sentence, five quiet seconds accept it")
    func finishedSentenceFive() async {
        #expect(await !quietEnds(after: ["i'm", "in", "london."], seconds: 4))
        #expect(await quietEnds(after: ["i'm", "in", "london."], seconds: 5))
    }

    @Test("after filler or an unfinished sentence the grace is longer: five seconds isn't enough, eight is")
    func unfinishedGetsGrace() async {
        #expect(await !quietEnds(after: ["i'm", "in", "um"], seconds: 5))
        #expect(await quietEnds(after: ["i'm", "in", "um"], seconds: 8))
        #expect(await !quietEnds(after: ["london", "and"], seconds: 7))
        #expect(await quietEnds(after: ["london", "and"], seconds: 8))
    }

    @Test("\"hold on\" waits twenty seconds; a command alone is quick")
    func holdOnAndCommands() async {
        #expect(await !quietEnds(after: ["hold", "on"], seconds: 19))
        #expect(await quietEnds(after: ["hold", "on"], seconds: 20))
        #expect(await !quietEnds(after: ["skip"], seconds: 1))
        #expect(await quietEnds(after: ["skip"], seconds: 2))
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
        clock.advance(by: .seconds(3))
        // a hum re-read as the same words: no new event, and the five seconds keep counting
        recognizer.say(.partial(words: ["london."], final: false))
        for _ in 0 ..< 100 {
            await Task.yield()
        }
        #expect(heard.events.count == 1)
        clock.advance(by: .seconds(2))
        await settle { recognizer.finishes == 1 }
        ear.stop()
        await task.value
    }
}
