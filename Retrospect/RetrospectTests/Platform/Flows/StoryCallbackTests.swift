import Foundation
import Observation
@testable import Retrospect
import Testing

/// Notifications the test reads back: the permission it is told, and every schedule.
@MainActor
private final class RecordingNotifier: Flows.Notifying {
    struct Sent: Equatable {
        let id: String
        let title: String
        let body: String
        let after: TimeInterval?
    }

    var granted: Flows.NotificationPermission
    private(set) var requests = 0
    private(set) var sent: [Sent] = []

    init(_ permission: Flows.NotificationPermission) {
        granted = permission
    }

    func permission() async -> Flows.NotificationPermission {
        granted
    }

    func requestPermission() async -> Bool {
        requests += 1
        return granted == .granted
    }

    func schedule(id: String, title: String, body: String, after: TimeInterval?) async {
        sent.append(Sent(id: id, title: title, body: body, after: after))
    }
}

/// The person's two marks, in memory.
private actor MemoryMarks: Flows.CallbackMarks {
    var armed = false
    var sent = false

    init(armed: Bool = false, sent: Bool = false) {
        self.armed = armed
        self.sent = sent
    }

    func callbackArmed() -> Bool {
        armed
    }

    func markCallbackArmed() {
        armed = true
    }

    func callbackSent() -> Bool {
        sent
    }

    func markCallbackSent() -> Bool {
        sent = true
        return true
    }
}

/// A first episode the test moves by hand; counts refreshes.
@MainActor @Observable
private final class MovingEpisode: Flows.FirstEpisode {
    var state: Flows.FirstEpisodeState
    private(set) var refreshes = 0

    init(_ state: Flows.FirstEpisodeState) {
        self.state = state
    }

    func refresh() async {
        refreshes += 1
    }
}

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct StoryCallbackTests {
    private let clock = TestClock()

    private func settle(_ condition: () async -> Bool) async {
        for _ in 0 ..< 400 {
            if await condition() {
                return
            }
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(1))
        }
    }

    @Test("founder 7 Dec: the title, and one line naming the person's most specific topic with a reason to open")
    func words() {
        #expect(LiveStoryCallback.title == "your first story is ready.")
        let sam = GettingReadyScenario.gettingReady.answers
        #expect(
            LiveStoryCallback.body(answers: sam, storyTitle: "Sunday Walks")
                == "\u{201C}a small studio's first app\u{201D}, and what your week says about it.",
            "their own words first"
        )
        #expect(
            LiveStoryCallback.body(answers: [.keepMeaning: "the portfolio I keep putting off", .workingOn: "work"], storyTitle: nil)
                == "\u{201C}the portfolio i keep putting off\u{201D}, and one small way into it this week.",
            "the most specific answer wins; \"I\" is not a name"
        )
        #expect(LiveStoryCallback.body(answers: [:], storyTitle: "your week in motion.") == "your week in motion: what i found, in a few minutes.")
        #expect(
            LiveStoryCallback.body(answers: [:], storyTitle: "Lunch With Priya") == LiveStoryCallback.fallbackBody,
            "a title-case title can't tell a name from a word, so it is passed over"
        )
        #expect(LiveStoryCallback.body(answers: [:], storyTitle: nil) == "it's about you, and it's short. open it when you have a minute.")
        #expect(LiveStoryCallback.body(answers: [:], storyTitle: "  ") == LiveStoryCallback.fallbackBody)
    }

    @Test("lock-screen rule: a topic, never a name, a number, money or health; where, who and what hurts are never named")
    func lockScreenSafe() {
        let unsafe = [
            "lunch with Priya on friday", "my therapy sessions", "paying off my debt", "losing 5 kg", "saving $2,000",
            "my anxiety at work", "the rent going up",
        ]
        for answer in unsafe {
            #expect(LiveStoryCallback.body(answers: [.onYourMind: answer], storyTitle: nil) == LiveStoryCallback.fallbackBody, "\(answer)")
        }
        let never: [Flows.QuestionKey: String] = [
            .namePlace: "london", .people: "my sister", .struggle: "sleeping badly", .yesterday: "a long walk",
        ]
        #expect(LiveStoryCallback.body(answers: never, storyTitle: nil) == LiveStoryCallback.fallbackBody)
        let lone = LiveStoryCallback.body(answers: [.onYourMind: "Priya"], storyTitle: nil)
        #expect(lone != LiveStoryCallback.fallbackBody, "a lone first word may be capitalised")
        #expect(LiveStoryCallback.safeTopic("one two three four five six seven eight") == "one two three four five six\u{2026}")
        for line in [LiveStoryCallback.title, LiveStoryCallback.fallbackBody] + LiveStoryCallback.answerReasons.map(\.reason) {
            #expect(line == line.lowercased())
            #expect(!line.contains("\u{2014}"))
        }
    }

    @Test("what a first-episode state means: wait, send with its title, or nothing is coming")
    func outcomes() {
        #expect(LiveStoryCallback.outcome(of: .waiting(since: Date())) == .wait)
        #expect(LiveStoryCallback.outcome(of: SampleFirstEpisode.readyState) == .ready(title: SampleFirstEpisode.title))
        #expect(LiveStoryCallback.outcome(of: .unavailable(title: "x")) == .ready(title: "x"))
        #expect(LiveStoryCallback.outcome(of: .quiet(line: "a quiet week.")) == .nothingComing)
    }

    @Test("armed: it asks every 30 s while waiting, then sends once when the story is made, and marks it sent")
    func sendsOnceWhenReady() async {
        let episode = MovingEpisode(.waiting(since: Date()))
        let notifier = RecordingNotifier(.granted)
        let marks = MemoryMarks()
        let callback = LiveStoryCallback(episode: episode, marks: marks, notifier: notifier, clock: clock)
        callback.arm(answers: [:])
        await settle { episode.refreshes == 1 && clock.pendingSleeps >= 1 }
        #expect(notifier.sent.isEmpty)
        #expect(await marks.armed)
        episode.state = .ready(
            Flows.PlaybackItem(id: "e1", kind: .episode, title: "Sunday Walks", parts: [], durationSeconds: 60),
            title: "Sunday Walks", durationSeconds: 60
        )
        clock.advance(by: LiveStoryCallback.watchEvery)
        await settle { !notifier.sent.isEmpty }
        #expect(notifier.sent == [.init(
            id: LiveStoryCallback.notificationID, title: "your first story is ready.", body: LiveStoryCallback.fallbackBody, after: nil
        )])
        #expect(await marks.sent)
        // arming again never sends a second
        callback.arm(answers: [:])
        await settle { episode.refreshes >= 3 }
        #expect(notifier.sent.count == 1)
        callback.stop()
    }

    @Test("without permission nothing is sent, and nothing is marked sent")
    func noPermissionNoSend() async {
        let notifier = RecordingNotifier(.denied)
        let marks = MemoryMarks()
        let callback = LiveStoryCallback(episode: MovingEpisode(SampleFirstEpisode.readyState), marks: marks, notifier: notifier, clock: clock)
        await callback.watchUntilReady()
        #expect(notifier.sent.isEmpty)
        #expect(await !marks.sent)
        #expect(notifier.requests == 0, "the callback never asks: the page's button does")
    }

    @Test("a quiet week: nothing is coming, so nothing is sent and the watch ends")
    func quietEnds() async {
        let notifier = RecordingNotifier(.granted)
        let callback = LiveStoryCallback(episode: MovingEpisode(.quiet(line: "a quiet week.")), marks: MemoryMarks(), notifier: notifier, clock: clock)
        await callback.watchUntilReady()
        #expect(notifier.sent.isEmpty)
    }

    @Test("a relaunch: armed and not sent watches again; already sent, or never armed, does nothing")
    func resume() async {
        for (armed, sent, expected) in [(true, false, 1), (true, true, 0), (false, false, 0)] {
            let notifier = RecordingNotifier(.granted)
            let episode = MovingEpisode(SampleFirstEpisode.readyState)
            let callback = LiveStoryCallback(episode: episode, marks: MemoryMarks(armed: armed, sent: sent), notifier: notifier, clock: clock)
            await callback.resume()
            await settle { notifier.sent.count == expected && (expected == 0 || episode.refreshes > 0) }
            for _ in 0 ..< 20 {
                await Task.yield()
            }
            #expect(notifier.sent.count == expected)
            callback.stop()
        }
    }

    @Test("stopped with the person's stack: nothing more is asked or sent")
    func stopped() async {
        let notifier = RecordingNotifier(.granted)
        let episode = MovingEpisode(SampleFirstEpisode.readyState)
        let callback = LiveStoryCallback(episode: episode, marks: MemoryMarks(), notifier: notifier, clock: clock)
        callback.stop()
        callback.arm(answers: [:])
        await callback.watchUntilReady()
        #expect(notifier.sent.isEmpty)
        #expect(episode.refreshes == 0)
    }

    @Test("DEBUG -CallbackSoon: arming sends after soonAfter seconds, without the watch")
    func soon() async {
        let notifier = RecordingNotifier(.granted)
        let episode = MovingEpisode(.waiting(since: Date()))
        let callback = LiveStoryCallback(episode: episode, marks: MemoryMarks(), notifier: notifier, clock: clock, soon: true)
        callback.arm(answers: [:])
        await settle { !notifier.sent.isEmpty }
        #expect(notifier.sent.first?.after == LiveStoryCallback.soonAfter)
        #expect(notifier.sent.first?.body == LiveStoryCallback.fallbackBody)
        #expect(episode.refreshes == 0)
    }
}
