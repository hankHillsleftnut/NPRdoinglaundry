import AVFoundation
import Foundation
@testable import Retrospect
import Testing

/// F576: the journal's ear on the phone's own recogniser. It hands over the words so far and closes by itself,
/// keeping them: after a quiet, on silence, on an interruption, on a route change. It never sends.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct LiveJournalEarTests {
    @MainActor
    private final class Heard {
        var events: [Flows.JournalHeard] = []
        var finished = false

        func collect(_ stream: AsyncStream<Flows.JournalHeard>) async {
            for await event in stream {
                events.append(event)
            }
            finished = true
        }
    }

    /// Route changes the test fires by hand.
    @MainActor
    private final class Routes {
        private var continuation: AsyncStream<Void>.Continuation?
        private(set) var watched = 0

        func stream() -> AsyncStream<Void> {
            watched += 1
            let (stream, continuation) = AsyncStream.makeStream(of: Void.self)
            self.continuation = continuation
            return stream
        }

        func change() { continuation?.yield() }
    }

    private func settle(_ condition: () -> Bool) async {
        for _ in 0 ..< 5000 where !condition() {
            await Task.yield()
        }
        #expect(condition())
    }

    private func ear(
        _ recognizer: ScriptedRecognizer, clock: TestClock = TestClock(), routes: Routes? = nil, restricted: Bool = false
    ) -> LiveJournalEar {
        let routes = routes ?? Routes()
        return LiveJournalEar(recognizer: recognizer, clock: clock, isRestricted: { restricted }, routeChanges: { routes.stream() })
    }

    @Test("the mic is offered when the phone can listen, and when it could if it were allowed; never when it can't")
    func offersTheMic() {
        let recognizer = ScriptedRecognizer()
        let ear = ear(recognizer)
        #expect(ear.canListen)
        recognizer.availability = .unavailable
        #expect(!ear.canListen)
        // refused: still offered, so a tap can say how to turn it on
        recognizer.isDenied = true
        #expect(ear.canListen)
        #expect(ear.level == nil)
    }

    @Test("restricted (Screen Time, a profile): no mic is offered, and no way to settings the person can't use")
    func restricted() async {
        let recognizer = ScriptedRecognizer()
        recognizer.availability = .unavailable
        recognizer.isDenied = true
        let ear = ear(recognizer, restricted: true)
        #expect(!ear.canListen)
        let heard = Heard()
        await heard.collect(ear.listen())
        #expect(heard.events == [.closed(.unavailable)])
        #expect(recognizer.requests == 0)
    }

    @Test("the mic again: no more sound is taken, the last words still arrive, and the ear closes on the final result")
    func finishWaitsForTheLastWords() async {
        let recognizer = ScriptedRecognizer()
        let clock = TestClock()
        let ear = ear(recognizer, clock: clock)
        let heard = Heard()
        let stream = ear.listen()
        let task = Task { await heard.collect(stream) }
        await settle { recognizer.starts == 1 }
        recognizer.say(.partial(words: ["slept"], final: false))
        await settle { heard.events.count == 1 }
        ear.finish()
        #expect(recognizer.finishes == 1)
        #expect(recognizer.stops == 0)
        // asked twice, finished once
        ear.finish()
        #expect(recognizer.finishes == 1)
        recognizer.say(.partial(words: ["slept", "badly."], final: true))
        await task.value
        #expect(heard.events == [.words(["slept"]), .words(["slept", "badly."]), .closed(.quiet)])
        #expect(recognizer.stops == 1)
        await settle { clock.heldSleeps == 0 }
    }

    @Test("the mic again with no final result: the ear gives up after a moment and closes, keeping what it has")
    func finishGivesUp() async {
        let recognizer = ScriptedRecognizer()
        let clock = TestClock()
        let ear = ear(recognizer, clock: clock)
        let heard = Heard()
        let stream = ear.listen()
        let task = Task { await heard.collect(stream) }
        await settle { recognizer.starts == 1 }
        recognizer.say(.partial(words: ["slept"], final: false))
        await settle { heard.events.count == 1 }
        ear.finish()
        // the quiet watch is gone: only the short wait for the final result is left
        await settle { clock.pendingSleeps == 1 }
        clock.advance(by: VoiceTiming.finalResultWait)
        await task.value
        #expect(heard.events == [.words(["slept"]), .closed(.quiet)])
    }

    @Test("the mic again before a word, or with the recogniser ending: quiet, never 'didn't catch that'")
    func finishWithoutWords() async {
        let recognizer = ScriptedRecognizer()
        let ear = ear(recognizer)
        let heard = Heard()
        let stream = ear.listen()
        let task = Task { await heard.collect(stream) }
        await settle { recognizer.starts == 1 }
        ear.finish()
        recognizer.say(.ended)
        await task.value
        #expect(heard.events == [.closed(.quiet)])
    }

    @Test("the recogniser starting over after a pause adds to the turn; a revision still replaces")
    func restartAfterAPause() async {
        #expect(Flows.JournalTranscript.restarted(from: ["slept", "badly", "again"], to: ["long"]))
        #expect(!Flows.JournalTranscript.restarted(from: ["slept", "badly", "again"], to: ["slept"]))
        #expect(!Flows.JournalTranscript.restarted(from: ["i", "scream"], to: ["icecream"]))
        #expect(!Flows.JournalTranscript.restarted(from: ["slept", "badly", "again"], to: ["slipped", "badly", "again"]))
        #expect(!Flows.JournalTranscript.restarted(from: ["slept", "badly", "again"], to: []))
        #expect(!Flows.JournalTranscript.restarted(from: [], to: ["long"]))
        let recognizer = ScriptedRecognizer()
        let ear = ear(recognizer)
        let heard = Heard()
        let stream = ear.listen()
        let task = Task { await heard.collect(stream) }
        await settle { recognizer.starts == 1 }
        recognizer.say(.partial(words: ["slept", "badly", "again"], final: false))
        recognizer.say(.partial(words: ["slipped", "badly", "again"], final: false))
        recognizer.say(.partial(words: ["long"], final: false))
        recognizer.say(.partial(words: ["long", "day"], final: false))
        await settle { heard.events.count == 4 }
        ear.stop()
        await task.value
        #expect(heard.events == [
            .words(["slept", "badly", "again"]),
            .words(["slipped", "badly", "again"]),
            .words(["slipped", "badly", "again", "long"]),
            .words(["slipped", "badly", "again", "long", "day"]),
        ])
    }

    @Test("words arrive as they are heard; a quiet after them closes the ear and nothing is sent")
    func quietClosesKeepingWords() async {
        let recognizer = ScriptedRecognizer()
        let clock = TestClock()
        let ear = ear(recognizer, clock: clock)
        let heard = Heard()
        let stream = ear.listen()
        let task = Task { await heard.collect(stream) }
        await settle { recognizer.starts == 1 && clock.pendingSleeps == 1 }
        recognizer.level = 0.4
        #expect(ear.level == 0.4)
        recognizer.say(.partial(words: ["slept"], final: false))
        await settle { heard.events.count == 1 && clock.pendingSleeps == 1 }
        recognizer.say(.partial(words: ["slept", "badly"], final: false))
        await settle { heard.events.count == 2 && clock.pendingSleeps == 1 }
        // the same words again (a hum re-read) are not news and do not hold the ear open
        recognizer.say(.partial(words: ["slept", "badly"], final: false))
        recognizer.level = 0
        clock.advance(by: Flows.JournalVoiceTiming.quietAfterWords - .milliseconds(100))
        for _ in 0 ..< 100 {
            await Task.yield()
        }
        #expect(!heard.finished)
        clock.advance(by: .milliseconds(100))
        await task.value
        #expect(heard.events == [.words(["slept"]), .words(["slept", "badly"]), .closed(.quiet)])
        #expect(recognizer.stops == 1)
        #expect(recognizer.finishes == 0)
        #expect(ear.level == nil)
    }

    @Test("a voice still at the mic holds the ear open past the quiet, until it stops")
    func voiceHoldsTheEarOpen() async {
        let recognizer = ScriptedRecognizer()
        let clock = TestClock()
        let ear = ear(recognizer, clock: clock)
        let heard = Heard()
        let stream = ear.listen()
        let task = Task { await heard.collect(stream) }
        await settle { recognizer.starts == 1 && clock.pendingSleeps == 1 }
        recognizer.say(.partial(words: ["and"], final: false))
        await settle { heard.events.count == 1 && clock.pendingSleeps == 1 }
        recognizer.level = 0.9
        clock.advance(by: Flows.JournalVoiceTiming.quietAfterWords)
        // the quiet ran out with a voice at the mic: it waits a slice, still open
        await settle { clock.pendingSleeps == 1 }
        #expect(!heard.finished)
        recognizer.level = 0
        clock.advance(by: VoiceTiming.stillTalkingSlice)
        await task.value
        #expect(heard.events == [.words(["and"]), .closed(.quiet)])
    }

    @Test("a noisy room can't hold the ear open: it closes at the cap")
    func noiseIsCapped() async {
        let recognizer = ScriptedRecognizer()
        let clock = TestClock()
        let ear = ear(recognizer, clock: clock)
        let heard = Heard()
        let stream = ear.listen()
        let task = Task { await heard.collect(stream) }
        await settle { recognizer.starts == 1 && clock.pendingSleeps == 1 }
        recognizer.say(.partial(words: ["and"], final: false))
        await settle { heard.events.count == 1 && clock.pendingSleeps == 1 }
        recognizer.level = 0.9
        clock.advance(by: Flows.JournalVoiceTiming.quietAfterWords)
        let slices = Int(VoiceTiming.stillTalkingLongest / VoiceTiming.stillTalkingSlice)
        for _ in 0 ..< slices {
            await settle { clock.pendingSleeps == 1 }
            #expect(!heard.finished)
            clock.advance(by: VoiceTiming.stillTalkingSlice)
        }
        await task.value
        #expect(heard.events.last == .closed(.quiet))
    }

    @Test("nothing said at all: the mic never stays open on a silent room")
    func silenceCloses() async {
        let recognizer = ScriptedRecognizer()
        let clock = TestClock()
        let ear = ear(recognizer, clock: clock)
        let heard = Heard()
        let stream = ear.listen()
        let task = Task { await heard.collect(stream) }
        await settle { recognizer.starts == 1 && clock.pendingSleeps == 1 }
        clock.advance(by: Flows.JournalVoiceTiming.silence)
        await task.value
        #expect(heard.events == [.closed(.quiet)])
        #expect(recognizer.stops == 1)
    }

    @Test("a call or the recogniser giving up closes the ear as interrupted")
    func interruptionCloses() async {
        let recognizer = ScriptedRecognizer()
        let ear = ear(recognizer)
        let heard = Heard()
        let stream = ear.listen()
        let task = Task { await heard.collect(stream) }
        await settle { recognizer.starts == 1 }
        recognizer.say(.partial(words: ["i", "think"], final: false))
        await settle { heard.events.count == 1 }
        recognizer.say(.ended)
        await task.value
        #expect(heard.events == [.words(["i", "think"]), .closed(.interrupted)])
        #expect(ear.level == nil)
    }

    @Test("headphones in or out close the ear as interrupted; the ear's own session starting does not count as one")
    func routeChangeCloses() async {
        let recognizer = ScriptedRecognizer()
        let routes = Routes()
        let ear = ear(recognizer, routes: routes)
        let heard = Heard()
        let stream = ear.listen()
        let task = Task { await heard.collect(stream) }
        await settle { recognizer.starts == 1 && routes.watched == 1 }
        // let the watcher reach its wait before the change is fired
        for _ in 0 ..< 100 {
            await Task.yield()
        }
        routes.change()
        await task.value
        #expect(heard.events == [.closed(.interrupted)])
        #expect(recognizer.stops == 1)
        #expect(Flows.JournalVoiceTiming.endsListening(routeChange: .oldDeviceUnavailable))
        #expect(Flows.JournalVoiceTiming.endsListening(routeChange: .newDeviceAvailable))
        #expect(!Flows.JournalVoiceTiming.endsListening(routeChange: .categoryChange))
        #expect(!Flows.JournalVoiceTiming.endsListening(routeChange: .override))
    }

    @Test("the mic refused: iOS is asked once per try, the ear closes as refused and never starts")
    func refusalCloses() async {
        let recognizer = ScriptedRecognizer()
        recognizer.access = .denied
        let ear = ear(recognizer)
        let heard = Heard()
        await heard.collect(ear.listen())
        #expect(heard.events == [.closed(.refused)])
        #expect(recognizer.requests == 1)
        #expect(recognizer.starts == 0)
        #expect(!ear.isAskingAccess)
        // refused on an earlier launch: iOS is not asked again, the answer is the same
        recognizer.isDenied = true
        let again = Heard()
        await again.collect(ear.listen())
        #expect(again.events == [.closed(.refused)])
        #expect(recognizer.requests == 1)
    }

    @Test("a phone that can't recognise speech right now closes as unavailable")
    func unavailableCloses() async {
        let recognizer = ScriptedRecognizer()
        recognizer.availability = .unavailable
        let ear = ear(recognizer)
        let heard = Heard()
        await heard.collect(ear.listen())
        #expect(heard.events == [.closed(.unavailable)])
        #expect(recognizer.requests == 0)
    }

    @Test("stop closes the mic without a closing word, and late words from that turn are dropped")
    func stopIsSilent() async {
        let recognizer = ScriptedRecognizer()
        let clock = TestClock()
        let ear = ear(recognizer, clock: clock)
        let heard = Heard()
        let stream = ear.listen()
        let task = Task { await heard.collect(stream) }
        await settle { recognizer.starts == 1 }
        recognizer.say(.partial(words: ["hello"], final: false))
        await settle { heard.events.count == 1 }
        ear.stop()
        await task.value
        #expect(heard.events == [.words(["hello"])])
        #expect(recognizer.stops == 1)
        #expect(ear.level == nil)
        await settle { clock.heldSleeps == 0 }
    }
}
