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
            for await event in stream { events.append(event) }
            finished = true
        }
    }

    private func settle(_ condition: () -> Bool) async {
        for _ in 0 ..< 5000 where !condition() { await Task.yield() }
        #expect(condition())
    }

    @Test("words arrive in order; quiet ends the answer 1.6 seconds after the last partial")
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
        clock.advance(by: .seconds(1))
        #expect(!heard.finished)
        clock.advance(by: .milliseconds(600))
        await task.value
        #expect(heard.events == [.partial(["the"]), .partial(["the", "investor"]), .ended])
        #expect(recognizer.stops == 1)
        #expect(log.events == [.listening(.started), .listening(.ended)])
        #expect(ContentCheck.values(in: log.events).isEmpty)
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

    @Test("silence stays open after ten seconds; an interruption ends only a spoken answer")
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
        for _ in 0 ..< 100 { await Task.yield() }
        #expect(!heard.finished)
        #expect(heard.events.isEmpty)
        recognizer.say(.partial(words: ["hello"], final: false))
        recognizer.say(.ended)
        await task.value
        #expect(heard.events == [.partial(["hello"]), .ended])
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
}
