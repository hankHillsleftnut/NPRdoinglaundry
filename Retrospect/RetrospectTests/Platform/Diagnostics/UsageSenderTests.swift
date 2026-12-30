import Foundation
@testable import Retrospect
import Testing

/// Contract 00 §5b from the app's side: the recorder's events leave in small batches, at most once, only while
/// someone is signed in and "help improve retro" is on, and never as someone else.
@Suite(.timeLimit(.minutes(1)))
struct UsageSenderTests {
    typealias Diagnostics = Platform.Diagnostics
    typealias Recorder = Platform.Diagnostics.Recorder
    typealias Sender = Platform.Diagnostics.UsageSender
    typealias SendEvents = Backend.Endpoints.SendEvents

    /// Who is signed in, set by the test.
    private final class Person: @unchecked Sendable {
        private let lock = NSLock()
        private var id: String?
        /// Answers queued ahead of `id`, one per ask.
        private var next: [String?] = []

        init(_ id: String? = "user-a") {
            self.id = id
        }

        var value: String? {
            lock.withLock { next.isEmpty ? id : next.removeFirst() }
        }

        func set(_ id: String?) {
            lock.withLock { self.id = id }
        }

        /// The next asks are answered with these, in order; after them, the set id again.
        func answer(_ ids: [String?]) {
            lock.withLock { next = ids }
        }
    }

    /// A clock the test moves by hand.
    private final class Now: @unchecked Sendable {
        private let lock = NSLock()
        private var date = Date(timeIntervalSince1970: 1_798_500_000)

        var value: Date {
            lock.withLock { date }
        }

        func advance(seconds: TimeInterval) {
            lock.withLock { date = date.addingTimeInterval(seconds) }
        }
    }

    private let backend = ScriptedBackend()
    private let person = Person()
    private let now = Now()
    private let reachability = ManualReachability()
    private let recorder: Recorder

    init() {
        let now = now
        recorder = Recorder(now: { now.value }, log: Platform.Log.Recorder())
    }

    private func sender(sharing: Bool = true) -> Sender {
        let person = person
        let now = now
        let reachability = reachability
        return Sender(
            recorder: recorder, backend: backend, sharing: sharing,
            person: { person.value }, isOnline: { await reachability.isOnline }, now: { now.value }
        )
    }

    private func record(_ count: Int, _ event: Diagnostics.Event = .screenShown(.journal)) async {
        for _ in 0 ..< count {
            await recorder.record(.event(event))
        }
    }

    private func keeping(_ times: Int = 1) {
        backend.script(SendEvents.self, Array(repeating: .success(SendEvents.Answer(keeping: true)), count: times))
    }

    private var batches: [[Diagnostics.Stamped<Diagnostics.Event>]] {
        backend.sent(SendEvents.self).map(\.batch.events)
    }

    // MARK: Sending

    @Test("what was recorded leaves as the app goes to the background, in order, under one session id")
    func sendsWhatWasRecorded() async {
        let sender = sender()
        keeping()
        await recorder.record(.event(.appLaunch))
        await recorder.record(.event(.screenShown(.signIn)))
        await recorder.record(.event(.controlTapped(.signInApple, on: .signIn)))

        await sender.send(at: .leaving)

        let sent = backend.sent(SendEvents.self)
        #expect(sent.count == 1)
        #expect(sent.first?.batch.events.map(\.body) == [.appLaunch, .screenShown(.signIn), .controlTapped(.signInApple, on: .signIn)])
        #expect(sent.first?.batch.events.allSatisfy { $0.at == now.value } == true)
        let session = await sender.sessionID
        #expect(sent.first?.batch.sessionId == session.uuidString.lowercased())
        #expect(await recorder.unsentCount == 0)
    }

    @Test("only events are sent: a request, a failure and a crash stay in their rings for a report")
    func onlyEvents() async {
        let sender = sender()
        keeping()
        await recorder.record(.request(Diagnostics.Request(method: .get, route: .meta, status: 200, ms: 12)))
        await recorder.record(.failure(Diagnostics.Failure(code: .network, screen: .journal)))
        await recorder.record(.crash(Diagnostics.Crash(kind: .hang)))
        #expect(await recorder.unsentCount == 0)

        await sender.send(at: .leaving)

        #expect(backend.sent.isEmpty, "nothing waiting means no request at all")
    }

    @Test("the door's shape: sessionId and events, each event the report's own JSON")
    func bodyShape() throws {
        let at = Date(timeIntervalSince1970: 1_792_661_400)
        let door = SendEvents(sessionID: UUID(), events: [
            Diagnostics.Stamped(at: at, body: .appLaunch),
            Diagnostics.Stamped(at: at, body: .controlTapped(.firstRunSend, on: .firstRun)),
        ])
        let object = try #require(try JSONSerialization.jsonObject(with: Backend.Coding.encoder.encode(door.batch)) as? [String: Any])
        #expect(Set(object.keys) == ["sessionId", "events"])
        let events = try #require(object["events"] as? [[String: Any]])
        #expect(Set(events[0].keys) == ["t", "kind"])
        #expect(events[1]["kind"] as? String == "control_tapped")
        #expect(events[1]["screen"] as? String == "first_run")
        #expect(events[1]["control"] as? String == "first_run.send")
        #expect(door.retry == .never && door.idempotencyKey == nil, "at most once: no key, no second send")
        #expect(door.requiresAuth)
    }

    // MARK: Batches

    @Test("a batch is never more than the door's 100; leaving sends everything waiting in up to three")
    func batchSize() async {
        let sender = sender()
        keeping(3)
        await record(250)

        await sender.send(at: .leaving)

        #expect(batches.map(\.count) == [100, 100, 50])
        #expect(await recorder.unsentCount == 0)
    }

    @Test("when events gather one batch goes, and the next waits a minute")
    func gatheredIsCalm() async {
        let sender = sender()
        keeping(3)
        await record(150)

        await sender.send(at: .gathered)
        await sender.send(at: .gathered)
        #expect(batches.map(\.count) == [100], "one batch, and nothing more inside the pause")
        #expect(await recorder.unsentCount == 50)

        now.advance(seconds: Sender.pause)
        await sender.send(at: .gathered)
        #expect(batches.map(\.count) == [100, 50])
    }

    @Test("the recorder says when 50 have gathered, and a started sender sends them")
    func gatheringStartsASend() async {
        let sender = sender()
        keeping()
        await sender.start()

        await record(Recorder.gatherSize)

        for _ in 0 ..< 10000 where backend.sent(SendEvents.self).isEmpty {
            await Task.yield()
        }
        #expect(batches.map(\.count) == [Recorder.gatherSize])
    }

    @Test("never more than four batches in a minute, whatever asks")
    func staysUnderTheMinuteLimit() async {
        let sender = sender()
        keeping(10)
        for _ in 0 ..< 6 {
            await record(1)
            await sender.send(at: .leaving)
        }
        #expect(batches.count == Sender.mostAMinute)
        #expect(await recorder.unsentCount == 2, "the rest wait; they are not lost")

        now.advance(seconds: 60)
        await sender.send(at: .leaving)
        #expect(batches.count == Sender.mostAMinute + 1)
    }

    @Test("the list waiting to be sent holds 300 at most: the oldest go first")
    func waitingIsCapped() async {
        await record(Recorder.unsentCap, .screenShown(.journal))
        await record(5, .screenShown(.brief))
        #expect(await recorder.unsentCount == Recorder.unsentCap)
        let (taken, _) = await recorder.takeUnsent(upTo: Recorder.unsentCap)
        #expect(taken.suffix(5).map(\.body) == Array(repeating: .screenShown(.brief), count: 5))
    }

    // MARK: At most once

    @Test("a batch is forgotten as it is sent: a refused batch is lost and never sent again")
    func forgottenOnSend() async {
        let sender = sender()
        backend.script(SendEvents.self, [.failure(Backend.Failure(.rateLimited(retryAfter: nil))), .success(SendEvents.Answer(keeping: true))])
        await record(3, .screenShown(.journal))

        await sender.send(at: .leaving)
        #expect(batches.count == 1)
        #expect(await recorder.unsentCount == 0, "taken out before the send, whatever the answer")

        await record(2, .screenShown(.brief))
        now.advance(seconds: Sender.pause)
        await sender.send(at: .leaving)
        #expect(batches.count == 2)
        #expect(batches.last?.map(\.body) == [.screenShown(.brief), .screenShown(.brief)], "the lost batch is not in the next one")
    }

    @Test("a failure stops the round: the batches behind it wait, they are not thrown at a door that just refused")
    func aFailureStopsTheRound() async {
        let sender = sender()
        backend.script(SendEvents.self, [.failure(Backend.Failure(.offline))])
        await record(150)

        await sender.send(at: .leaving)

        #expect(batches.count == 1)
        #expect(await recorder.unsentCount == 50)
    }

    @Test("offline nothing is taken, so nothing is lost")
    func offlineKeepsWaiting() async {
        let sender = sender()
        reachability.set(online: false)
        await record(3)

        await sender.send(at: .leaving)

        #expect(backend.sent.isEmpty)
        #expect(await recorder.unsentCount == 3)
    }

    @Test("keeping: false stops the app sending until its next launch, and nothing more waits")
    func keepingFalseStops() async {
        let sender = sender()
        backend.script(SendEvents.self, [.success(SendEvents.Answer(keeping: false)), .success(SendEvents.Answer(keeping: true))])
        await record(150)

        await sender.send(at: .leaving)
        #expect(batches.count == 1, "the round stops at the answer")
        #expect(await sender.stopped)

        await record(20)
        now.advance(seconds: 3600)
        await sender.send(at: .leaving)
        await sender.send(at: .gathered)
        #expect(batches.count == 1)
        #expect(await recorder.unsentCount == 0)

        await sender.setSharing(true)
        await record(5)
        #expect(await recorder.unsentCount == 0, "the switch does not start it again: only a launch does")
    }

    // MARK: The switch

    @Test("off sends nothing, drops what was waiting at once, and keeps nothing more")
    func offSendsNothing() async {
        let sender = sender()
        keeping(2)
        await record(7)

        await sender.setSharing(false)
        #expect(await recorder.unsentCount == 0, "dropped at once")
        await record(4)
        #expect(await recorder.unsentCount == 0, "nothing more waits while it is off")
        await sender.send(at: .leaving)
        await sender.send(at: .gathered)
        #expect(backend.sent.isEmpty)

        await sender.setSharing(true)
        await record(2, .screenShown(.entries))
        await sender.send(at: .leaving)
        #expect(batches.map { $0.map(\.body) } == [[.screenShown(.entries), .screenShown(.entries)]], "on again starts from empty")
    }

    @Test("a sender that starts off sends nothing, even with events waiting in the recorder")
    func startsOff() async {
        let sender = sender(sharing: false)
        await record(3)
        await sender.send(at: .leaving)
        #expect(backend.sent.isEmpty)
    }

    @Test("turning it off does not touch the rings: send a report still has every event")
    func theReportBufferIsUntouched() async throws {
        let database = try Store.LocalDatabase.inMemory()
        await recorder.attach(database)
        let sender = sender()
        keeping()
        await record(6)

        await sender.send(at: .leaving)
        await sender.setSharing(false)
        await record(2)

        #expect(try await recorder.rows(in: .events).count == 8)
    }

    @Test("the switch is on until the person turns it off")
    func preferenceDefaultsOn() throws {
        let name = "usage-preference-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        #expect(Diagnostics.UsagePreference.isOn(in: defaults))
        defaults.set(false, forKey: Diagnostics.UsagePreference.key)
        #expect(!Diagnostics.UsagePreference.isOn(in: defaults))
    }

    // MARK: Whose events

    @Test("signed out nothing is sent; the sign-in pages' events wait and go with the person who signs in")
    func signedOutWaits() async {
        let sender = sender()
        keeping()
        person.set(nil)
        await record(2, .screenShown(.signIn))

        await sender.send(at: .leaving)
        #expect(backend.sent.isEmpty)
        #expect(await recorder.unsentCount == 2)

        person.set("user-a")
        await sender.send(at: .leaving)
        #expect(batches.map(\.count) == [2])
    }

    @Test("an account switch: what the first person did is dropped at sign-out and never sent as the second")
    func accountSwitch() async {
        let sender = sender()
        keeping()
        await record(5, .screenShown(.journal))

        await recorder.detach() // user-a signs out
        person.set("user-b")
        await record(1, .screenShown(.youreIn))
        await sender.send(at: .leaving)

        #expect(batches.map { $0.map(\.body) } == [[.screenShown(.youreIn)]], "only what happened after the sign-out")
    }

    @Test("a batch taken under one person is dropped, not sent, when someone else is signed in by the time it leaves")
    func aBatchNeverChangesHands() async {
        let sender = sender()
        keeping()
        await record(3)
        person.answer(["user-a", "user-b"]) // the person when the round starts, then when the batch is about to leave

        await sender.send(at: .leaving)

        #expect(backend.sent.isEmpty)
        #expect(await recorder.unsentCount == 0, "dropped, never kept for the other person")
    }
}
