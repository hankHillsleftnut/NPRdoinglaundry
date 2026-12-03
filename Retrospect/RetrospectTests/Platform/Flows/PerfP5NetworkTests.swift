import Foundation
@testable import Retrospect
import Testing

/// Perf audit batch P5 (16 Nov; A6, A7, A19, A21): what each screen asks the server for, counted on the scripted
/// backend. The counts in the test names are the numbers the batch reports.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct PerfP5NetworkTests {
    typealias Message = Backend.Threads.Message
    typealias Endpoints = Backend.Endpoints

    private let now = Date(timeIntervalSince1970: 1_792_591_200)
    private let scripted = ScriptedBackend()
    private let clock = TestClock()
    private let ledger = Store.ThreadLedger()
    private let threads: LiveThreads
    private let data: LiveJournalData

    init() throws {
        let database = try Store.LocalDatabase.inMemory()
        let now = now
        let log = Platform.Log.Recorder()
        let outbox = Store.Outbox(
            database: database, sender: Store.ClientSender(client: scripted, threads: ledger), now: { now }, timeZone: { .gmt },
            jitter: { $0 }, pick: { _ in 0 }, sleep: { _ in try await Task.sleep(for: .seconds(3600)) }, log: log
        )
        threads = LiveThreads(client: scripted, ledger: ledger, clock: clock)
        data = LiveJournalData(
            repository: Platform.Repositories.Journal(database: database, client: scripted, now: { now }, timeZone: { .gmt }),
            outbox: outbox, reachability: StreamingReachability(), now: { now }, timeZone: { .gmt },
            clock: clock, conversation: scripted, threads: threads
        )
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        while !condition() {
            try Task.checkCancellation()
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    private func id(_ last: Int) -> String {
        String(format: "00000000-0000-4000-8000-000000000%03d", last)
    }

    private func sent(_ last: Int) -> Flows.Journal.Entry {
        Flows.Journal.Entry(local: id(last), kind: .typed, text: "x", createdAt: now, day: "2026-10-21", delivery: .sent)
    }

    private func summary(_ thread: String, legacy: Bool = false) -> Backend.Threads.Summary {
        .init(id: thread, title: nil, lastActivityAt: now, messageCount: 1, legacy: legacy, break: .init(reason: .first, at: now))
    }

    private func thread(_ name: String, message: Int, state: Message.ReplyState) -> Endpoints.ThreadByID.Found {
        .init(thread: summary(name), messages: [
            Message(
                id: id(message), threadId: name, position: 1, role: .person, text: "words", createdAt: now, day: "2026-10-21",
                reading: .read, replyState: state, replyTo: nil
            ),
        ])
    }

    private func said(_ text: String) -> Result<Endpoints.ThreadReply.Response, Backend.Failure> {
        .success(.init(reply: Message(
            id: UUID().uuidString.lowercased(), threadId: "t", position: 2, role: .retro, text: text, createdAt: now,
            day: "2026-10-21", reading: nil, replyState: nil, replyTo: nil
        )))
    }

    /// One thread whose message is still being answered, looked at: the reply door is asked.
    private func askAbout(_ answers: [Result<Endpoints.ThreadReply.Response, Backend.Failure>]) async -> Flows.Journal.Entry {
        scripted.script(Endpoints.ThreadsList.self, [.success(.init(threads: [summary("t")], nextCursor: nil))])
        scripted.script(Endpoints.ThreadByID.self, [.success(thread("t", message: 1, state: .pending))])
        scripted.script(Endpoints.ThreadReply.self, answers)
        await threads.refresh(covering: [sent(1)])
        return sent(1)
    }

    // MARK: A6: the journal's cold load

    @Test("A6: a cold journal load is 4 requests, and today, the brief and the guesses are in flight together (they were end to end)")
    func coldLoadAsksSideBySide() async throws {
        let gate = Gate()
        scripted.hold(Endpoints.EntriesToday.self, behind: gate)
        scripted.hold(Endpoints.BriefLatest.self, behind: gate)
        scripted.hold(Endpoints.GuessesList.self, behind: gate)
        let load = Task { await data.load() }
        // all three wait on the server at once: before A6 only today's request was out until it answered
        try await waitUntil { gate.waiting == 3 }
        #expect(scripted.sent.count == 3)
        gate.open()
        await load.value
        try await waitUntil { scripted.sent(Endpoints.ThreadsList.self).count == 1 }
        #expect(scripted.sent(Endpoints.EntriesToday.self).count == 1)
        #expect(scripted.sent(Endpoints.BriefLatest.self).count == 1)
        #expect(scripted.sent(Endpoints.GuessesList.self).count == 1)
        #expect(scripted.sent.count == 4, "today, brief, guesses and the threads list: nothing asked twice")
        data.stop()
    }

    @Test("A6: coming back within a minute asks nothing; a load never starts beside another")
    func refreshIsThrottled() async throws {
        await data.load()
        try await waitUntil { scripted.sent(Endpoints.ThreadsList.self).count == 1 }
        let after = scripted.sent.count
        await data.refresh()
        await data.refresh()
        #expect(scripted.sent.count == after)
        data.stop()
    }

    @Test("A6: a look reads today's 3 threads side by side: 1 list and 3 reads, all 3 in flight at once (they were one after another)")
    func threadsAreReadSideBySide() async throws {
        let listed = [summary("a"), summary("b"), summary("old", legacy: true), summary("c")]
        scripted.script(Endpoints.ThreadsList.self, [.success(.init(threads: listed, nextCursor: nil))])
        let gate = Gate()
        scripted.hold(Endpoints.ThreadByID.self, behind: gate)
        let look = Task { await threads.refresh(covering: [sent(1), sent(2), sent(3)]) }
        try await waitUntil { gate.waiting == 3 }
        #expect(Set(scripted.sent(Endpoints.ThreadByID.self).map(\.id)) == ["a", "b", "c"], "never an old entry's legacy thread")
        gate.open()
        await look.value
        #expect(scripted.sent(Endpoints.ThreadsList.self).count == 1 && scripted.sent(Endpoints.ThreadByID.self).count == 3)
        threads.stop()
    }

    @Test("A6: with nothing sent today a look reads the newest thread alone, as before: 1 list and 1 read")
    func nothingSentReadsOneThread() async {
        scripted.script(Endpoints.ThreadsList.self, [.success(.init(threads: [summary("a"), summary("b"), summary("c")], nextCursor: nil))])
        scripted.script(Endpoints.ThreadByID.self, [.success(thread("a", message: 1, state: .done))])
        await threads.refresh(covering: [])
        #expect(scripted.sent(Endpoints.ThreadByID.self).map(\.id) == ["a"])
        threads.stop()
    }

    @Test("A21: a new look at the threads ends the one before it; one look's answers are read, never two")
    func aNewLookEndsTheOneBefore() async throws {
        let gate = Gate()
        scripted.hold(Endpoints.ThreadsList.self, behind: gate)
        await data.load()
        try await waitUntil { gate.waiting == 1 }
        // a minute on the journal's clock is not needed: `load()` itself starts the next look
        await data.load()
        try await waitUntil { scripted.sent(Endpoints.ThreadsList.self).count == 2 }
        // the first look was cancelled while it waited: only the second is still out
        try await waitUntil { gate.waiting == 1 }
        gate.open()
        data.stop()
    }

    // MARK: A19: the reply door's own wait

    @Test("A19: the threads reply door's retryAfterSeconds is the wait: 7 s, not a fixed 20")
    func theDoorsHintIsTheWait() async throws {
        let entry = await askAbout([.failure(Backend.Failure(Backend.ErrorBody(code: "upstream_timeout", retryAfterSeconds: 7))), said("here.")])
        try await waitUntil { clock.pendingSleeps == 1 }
        #expect(threads.reply(for: entry) == .thinking)
        clock.advance(by: .seconds(6))
        try await Task.sleep(for: .milliseconds(50))
        #expect(scripted.sent(Endpoints.ThreadReply.self).count == 1, "never sooner than the door said")
        clock.advance(by: .seconds(1))
        try await waitUntil { threads.reply(for: entry) == .said("here.") }
        #expect(scripted.sent(Endpoints.ThreadReply.self).count == 2)
        threads.stop()
    }

    @Test("A19: with no hint the wait is still 20 s")
    func noHintWaitsTwentySeconds() async throws {
        let entry = await askAbout([.failure(Backend.Failure(.upstreamTimeout)), said("here.")])
        try await waitUntil { clock.pendingSleeps == 1 }
        clock.advance(by: .seconds(19))
        try await Task.sleep(for: .milliseconds(50))
        #expect(scripted.sent(Endpoints.ThreadReply.self).count == 1)
        clock.advance(by: .seconds(1))
        try await waitUntil { threads.reply(for: entry) == .said("here.") }
        threads.stop()
    }

    @Test("A19: a hint past the budget ends the asking at once (1 request, not 17), and so does the server's own fault", arguments: [
        Backend.Failure(.rateLimited(retryAfter: .seconds(3600))),
        Backend.Failure(Backend.ErrorBody(code: "rate_limited", retryAfterSeconds: 1800)),
        Backend.Failure(.internal),
    ])
    func aFarHintStopsTheAsking(_ failure: Backend.Failure) async throws {
        let entry = await askAbout([.failure(failure), said("never asked for")])
        try await waitUntil { threads.reply(for: entry) == nil && scripted.sent(Endpoints.ThreadReply.self).count == 1 }
        try await Task.sleep(for: .milliseconds(50))
        #expect(clock.pendingSleeps == 0)
        #expect(scripted.sent(Endpoints.ThreadReply.self).count == 1)
        #expect(threads.reply(for: entry) == nil, "the fixed line, until the next look")
        threads.stop()
    }

    @Test("A19: a rate limit that lifts inside the budget is waited out, then asked once more")
    func aShortRateLimitIsWaitedOut() async throws {
        let entry = await askAbout([.failure(Backend.Failure(.rateLimited(retryAfter: .seconds(45)))), said("here.")])
        try await waitUntil { clock.pendingSleeps == 1 }
        clock.advance(by: .seconds(45))
        try await waitUntil { threads.reply(for: entry) == .said("here.") }
        #expect(scripted.sent(Endpoints.ThreadReply.self).count == 2)
        threads.stop()
    }

    @Test("A19: the pacing: the hint when there is one, 20 s when there is none, never under a second, never past the budget")
    func pacing() {
        let budget = LiveThreads.replyBudget
        func hinted(_ seconds: Int) -> Backend.Failure {
            Backend.Failure(Backend.ErrorBody(code: "upstream_timeout", retryAfterSeconds: seconds))
        }
        #expect(budget == .seconds(320) && LiveJournalData.replyBudget == .seconds(300))
        #expect(Flows.ReplyPacing.wait(after: Backend.Failure(.upstreamTimeout), asked: 1, waited: .zero, budget: budget) == .seconds(20))
        #expect(Flows.ReplyPacing.wait(after: hinted(7), asked: 1, waited: .zero, budget: budget) == .seconds(7))
        #expect(Flows.ReplyPacing.wait(after: hinted(0), asked: 1, waited: .zero, budget: budget) == .seconds(1))
        #expect(Flows.ReplyPacing.wait(after: hinted(20), asked: 16, waited: .seconds(300), budget: budget) == .seconds(20))
        #expect(Flows.ReplyPacing.wait(after: hinted(20), asked: 17, waited: .seconds(320), budget: budget) == nil)
        #expect(Flows.ReplyPacing.wait(after: hinted(321), asked: 1, waited: .zero, budget: budget) == nil)
        // PR #420 L1: the count follows from the budget, so 40 quick asks (39 s of waiting) are nowhere near the end
        #expect(Flows.ReplyPacing.wait(after: hinted(1), asked: 40, waited: .seconds(39), budget: budget) == .seconds(1))
        #expect(Flows.ReplyPacing.mostAsks(within: budget) == 321)
        #expect(Flows.ReplyPacing.mostAsks(within: LiveJournalData.replyBudget) == 301)
        // the count still ends a run that lost track of the time
        #expect(Flows.ReplyPacing.wait(after: hinted(1), asked: 321, waited: .zero, budget: budget) == nil)
        // with no hint the old numbers stand: 17 asks on the threads door, 16 on the old one
        var (asks, waited) = (1, Duration.zero)
        while let wait = Flows.ReplyPacing.wait(after: Backend.Failure(.timedOut), asked: asks, waited: waited, budget: budget) {
            asks += 1
            waited += wait
        }
        #expect(asks == LiveThreads.replyAsks)
    }

    @Test("A19 (PR #420 L1): however short the door's hints, the asking never ends before the budget is used up", arguments: [0, 1, 2, 3, 7, 19])
    func theBudgetIsTheOnlyEnd(hint: Int) {
        for budget in [LiveThreads.replyBudget, LiveJournalData.replyBudget] {
            let failure = Backend.Failure(Backend.ErrorBody(code: "upstream_timeout", retryAfterSeconds: hint))
            let step = Duration.seconds(max(hint, 1))
            var (asks, waited) = (1, Duration.zero)
            while let wait = Flows.ReplyPacing.wait(after: failure, asked: asks, waited: waited, budget: budget) {
                asks += 1
                waited += wait
            }
            #expect(waited <= budget && waited + step > budget, "gave up after \(waited) of \(budget), \(asks) asks")
        }
    }

    @Test("A19: a failure carries the body's retryAfterSeconds whatever its code")
    func failuresCarryTheHint() {
        #expect(Backend.Failure(Backend.ErrorBody(code: "upstream_timeout", retryAfterSeconds: 12)).retryAfter == .seconds(12))
        #expect(Backend.Failure(Backend.ErrorBody(code: "upstream_timeout")).retryAfter == nil)
        #expect(Backend.Failure(Backend.ErrorBody(code: "rate_limited", retryAfterSeconds: 60)).retryAfter == .seconds(60))
        #expect(Backend.Failure(.rateLimited(retryAfter: .seconds(30))).retryAfter == .seconds(30))
        #expect(Backend.Failure(.spendLimited(retryAfter: nil)).retryAfter == nil)
        #expect(Backend.Failure(.offline).retryAfter == nil)
    }
}

/// A7, A14, A16, A17, A23: the tabs' looks, the old services and Apple's check.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct PerfP5LifecycleTests {
    private final class Owner {}

    @Test("A7: a look is due the first time, for another owner, a minute on, after a forget, or when the clock went back; never inside the minute")
    func lookThrottle() {
        var time = Date(timeIntervalSince1970: 1_792_591_200)
        let looks = LookThrottle(now: { time })
        let (a, b) = (Owner(), Owner())
        #expect(looks.begin(for: a))
        #expect(!looks.begin(for: a))
        time += 59
        #expect(!looks.begin(for: a))
        #expect(looks.begin(for: b), "another person's page is never held back by the last one's look")
        #expect(looks.begin(for: a))
        time += 60
        #expect(looks.begin(for: a))
        looks.forget()
        #expect(looks.begin(for: a), "a look that brought nothing is asked again at the next show")
        time -= 600
        #expect(looks.begin(for: a))
        #expect(LookThrottle.interval == LiveJournalData.refreshInterval)
    }

    private func goalsAnswer() -> Result<Backend.Goals.ReadOut, Backend.Failure> {
        .success(.init(read: .init(asOf: .distantPast, lines: [.init(key: "wants", text: "kept", guess: false, basedOn: [])])))
    }

    /// What `LiveGoalsRoot` does each time the tab is shown.
    private func showGoals(_ goals: LiveGoalsData, _ looks: LookThrottle) async {
        guard looks.begin(for: goals) else { return }
        await goals.load()
        if !LiveGoalsRoot.settled(goals) {
            looks.forget()
        }
    }

    @Test("A7: the goals tab shown 10 times in a minute asks once (it asked 10 times); a minute on it asks again")
    func goalsTabShownTenTimes() async {
        let client = ScriptedBackend()
        client.script(Backend.Endpoints.GoalsRead.self, Array(repeating: goalsAnswer(), count: 12))
        let goals = LiveGoalsData(repository: Platform.Repositories.Goals(client: client))
        var time = Date(timeIntervalSince1970: 1_792_591_200)
        let looks = LookThrottle(now: { time })
        for _ in 0 ..< 10 {
            await showGoals(goals, looks)
            time += 5
        }
        #expect(client.sent(Backend.Endpoints.GoalsRead.self).count == 1)
        time += 10
        await showGoals(goals, looks)
        #expect(client.sent(Backend.Endpoints.GoalsRead.self).count == 2)
        await goals.stop()
    }

    @Test("A7: a goals read that failed is asked for again at the very next show")
    func aFailedGoalsReadIsNotHeldBack() async {
        let client = ScriptedBackend()
        client.script(Backend.Endpoints.GoalsRead.self, [.failure(.init(.offline)), goalsAnswer()])
        let goals = LiveGoalsData(repository: Platform.Repositories.Goals(client: client))
        let looks = LookThrottle(now: { Date(timeIntervalSince1970: 1_792_591_200) })
        await showGoals(goals, looks)
        #expect(!LiveGoalsRoot.settled(goals.state))
        await showGoals(goals, looks)
        #expect(client.sent(Backend.Endpoints.GoalsRead.self).count == 2)
        #expect(LiveGoalsRoot.settled(goals.state))
        await showGoals(goals, looks)
        #expect(client.sent(Backend.Endpoints.GoalsRead.self).count == 2)
        await goals.stop()
    }

    @Test("DS-001: a goals look the server didn't answer is asked for again at the next show, whatever is on the page", arguments: [true, false])
    func anUnansweredGoalsLookIsStillOwed(_ hasContent: Bool) async {
        let client = ScriptedBackend()
        let first: Result<Backend.Goals.ReadOut, Backend.Failure> = hasContent ? goalsAnswer() : .success(.init(read: nil))
        client.script(Backend.Endpoints.GoalsRead.self, [first, .failure(.init(.timedOut)), .failure(.init(.transport)), first])
        let goals = LiveGoalsData(repository: Platform.Repositories.Goals(client: client))
        var time = Date(timeIntervalSince1970: 1_792_591_200)
        let looks = LookThrottle(now: { time })
        await showGoals(goals, looks)
        let shown = goals.state
        #expect(LiveGoalsRoot.settled(goals))
        time += 60
        for sent in 2 ... 3 {
            await showGoals(goals, looks)
            #expect(client.sent(Backend.Endpoints.GoalsRead.self).count == sent)
            #expect(goals.state == shown && !LiveGoalsRoot.settled(goals), "what is shown stays, and the look is still owed")
        }
        await showGoals(goals, looks)
        #expect(client.sent(Backend.Endpoints.GoalsRead.self).count == 4)
        #expect(LiveGoalsRoot.settled(goals), "an answer settles it")
        await showGoals(goals, looks)
        #expect(client.sent(Backend.Endpoints.GoalsRead.self).count == 4)
        await goals.stop()
    }

    @Test("A7: the roots hold their looks to the throttle, and only content the server gave settles a look")
    func theRootsUseTheThrottle() throws {
        let root = ReleaseRouteTableTests.appRoot
        let goals = try String(contentsOf: root.appendingPathComponent("Features/Goals/LiveGoalsRoot.swift"), encoding: .utf8)
        #expect(goals.contains("guard shellTab.isShown, looks.begin(for: goals) else { return }"))
        let you = try String(contentsOf: root.appendingPathComponent("Features/You/LiveYouRoot.swift"), encoding: .utf8)
        #expect(you.contains("guard shellTab.isShown, looks.begin(for: data) else { return }"))
        #expect(!LiveYouRoot.settled(.loading) && !LiveYouRoot.settled(.offline(nil)) && !LiveYouRoot.settled(.failed(.unknown)))
        #expect(LiveGoalsRoot.settled(.empty) && !LiveGoalsRoot.settled(.loading) && !LiveGoalsRoot.settled(.offline(nil)))
        #expect(!LiveGoalsRoot.settled(.failed(.unknown)))
    }

    @Test("A7: You at rest asks for the portrait and the sources together: both in flight at once (they were one after the other)")
    func youAtRestAsksSideBySide() async throws {
        let client = ScriptedBackend()
        let gate = Gate()
        client.hold(Backend.Endpoints.Portrait.self, behind: gate)
        client.hold(Backend.Endpoints.SourcesList.self, behind: gate)
        let repository = Platform.Repositories.You(client: client)
        let read = Task { try? await repository.atRest() }
        while gate.waiting < 2 {
            try Task.checkCancellation()
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(client.sent.count == 2)
        gate.open()
        _ = await read.value
        #expect(client.sent(Backend.Endpoints.Portrait.self).count == 1 && client.sent(Backend.Endpoints.SourcesList.self).count == 1)
    }

    @Test("A16, A17: under the new root the old Google Docs and Screen Time services are never built")
    func theOldServicesStayUnbuilt() {
        let services = OldRootServices(active: false)
        #expect(services.google == nil && services.screenTime == nil)
        #expect(!RetrospectApp.oldHooksActive(usesNewApp: true) && RetrospectApp.oldHooksActive(usesNewApp: false))
    }

    @Test("A8, A20 (PR #420 M1): under the new root a background task an older build queued ends at once: no sync, no next run")
    func anOldBackgroundTaskEndsUnderTheNewRoot() async {
        var (scheduled, synced, completed) = (0, 0, [Bool]())
        let work = IntegrationBackgroundTasks.fired(active: false, schedule: { scheduled += 1 }, sync: { synced += 1 }, complete: { completed.append($0) })
        #expect(work == nil && completed == [true], "iOS is told the task is done, straight away")
        await Task.yield()
        #expect(scheduled == 0 && synced == 0, "nothing is queued again and nothing is posted to the old routes")
    }

    @Test("A8, A20 (PR #420 M1): on the old home a background task still queues the next run and syncs, as before")
    func anOldBackgroundTaskStillRunsOnTheOldHome() async {
        var (scheduled, synced, completed) = (0, 0, [Bool]())
        let work = IntegrationBackgroundTasks.fired(active: true, schedule: { scheduled += 1 }, sync: { synced += 1 }, complete: { completed.append($0) })
        #expect(scheduled == 1 && completed.isEmpty, "the next run is queued before the sync starts")
        await work?.value
        #expect(synced == 1 && completed == [true])
    }

    @Test("A8, A20 (PR #420 M1): at launch the new root takes both old requests out of iOS's queue; the old home queues its next run")
    func launchCancelsTheOldRequestsUnderTheNewRoot() {
        var (scheduled, cancelled) = (0, [String]())
        IntegrationBackgroundTasks.atLaunch(active: false, schedule: { scheduled += 1 }, cancel: { cancelled.append($0) })
        #expect(scheduled == 0)
        #expect(cancelled == [IntegrationBackgroundTasks.refreshIdentifier, IntegrationBackgroundTasks.processingIdentifier])
        IntegrationBackgroundTasks.atLaunch(active: true, schedule: { scheduled += 1 }, cancel: { cancelled.append($0) })
        #expect(scheduled == 1 && cancelled.count == 2, "the old home cancels nothing")
        #expect(IntegrationBackgroundTasks.oldHomeRuns == RetrospectApp.oldHooksActive(usesNewApp: RetrospectApp.launchUsesNewApp))
    }

    @Test("A23: Apple is asked about the credential once an hour, not on every active scene (5 scenes: 1 ask, it was 5)")
    func appleIsAskedOnceAnHour() async throws {
        let h = try SessionHarness()
        h.serve(["/v2/auth/refresh": { _, _ in (200, SessionHarness.refreshAnswer(expiresAt: Date(timeIntervalSince1970: 1_792_570_500 + 7200))) }])
        for _ in 0 ..< 5 {
            await h.manager.becameActive()
            h.advance(60)
        }
        #expect(h.appleAsked.value == 1)
        h.advance(3600)
        await h.manager.becameActive()
        #expect(h.appleAsked.value == 2)
        // a revoked credential still signs the person out at the next check
        h.appleState.value = .revoked
        h.advance(3600)
        await h.manager.becameActive()
        #expect(h.recorder.events.contains(.appleCredentialRevoked))
    }

    @Test("A23: an answer Apple couldn't give is asked for again at the next active scene")
    func anUnknownAnswerIsAskedAgain() async throws {
        let h = try SessionHarness()
        h.appleState.value = .unknown
        await h.manager.becameActive()
        await h.manager.becameActive()
        #expect(h.appleAsked.value == 2)
    }
}
