import Foundation
@testable import Retrospect
import Testing

/// PW.everyone (contract 01 §8): with the paywall on, retro's reply needs a plan. The server answers
/// `subscription_required`; the message itself is sent and kept. The app never asks again by itself, shows a quiet
/// line where the reply would be, raises the plans only for a message the person just sent, and asks again once a
/// plan is confirmed.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct PaidRepliesTests {
    typealias Message = Backend.Threads.Message
    typealias Sent = Backend.Endpoints.JournalSend.Sent

    private let now = Date(timeIntervalSince1970: 1_792_591_200)
    private let scripted = ScriptedBackend()
    private let clock = TestClock()
    private let reachability = StreamingReachability()
    private let ledger = Store.ThreadLedger()
    private let gate = Flows.PlanGate()
    private let outbox: Store.Outbox
    private let threads: LiveThreads
    private let data: LiveJournalData
    private let needsPlan = Backend.Failure(Backend.ErrorBody(
        code: "subscription_required", message: "this part needs a subscription. everything you wrote is still here."
    ))

    init() throws {
        let database = try Store.LocalDatabase.inMemory()
        let now = now
        outbox = Store.Outbox(
            database: database, sender: Store.ClientSender(client: scripted, threads: ledger), now: { now }, timeZone: { .gmt },
            jitter: { $0 }, pick: { _ in 0 }, sleep: { _ in try await Task.sleep(for: .seconds(3600)) }, log: Platform.Log.Recorder()
        )
        threads = LiveThreads(client: scripted, ledger: ledger, clock: clock)
        data = LiveJournalData(
            repository: Platform.Repositories.Journal(database: database, client: scripted, now: { now }, timeZone: { .gmt }),
            outbox: outbox, reachability: reachability, now: { now }, timeZone: { .gmt },
            clock: clock, conversation: scripted, threads: threads
        )
        gate.follow(data)
    }

    // MARK: Helpers

    private func waitUntil(_ condition: () -> Bool) async throws {
        while !condition() {
            try Task.checkCancellation()
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    private func landed(_ id: String) -> Sent {
        Sent(
            message: Message(
                id: id, threadId: id, position: 1, role: .person, text: "words", createdAt: now, day: "2026-10-21",
                reading: .waiting, replyState: .notAsked, replyTo: nil, entryId: nil
            ),
            thread: .init(id: id, startsThread: true, break: .init(reason: .first, at: now))
        )
    }

    private func reply(_ text: String, to id: String) -> Backend.Endpoints.ThreadReply.Response {
        .init(reply: Message(
            id: UUID().uuidString.lowercased(), threadId: id, position: 2, role: .retro, text: text, createdAt: now,
            day: "2026-10-21", reading: nil, replyState: nil, replyTo: id
        ))
    }

    /// Writes one entry on the phone (nothing sent yet) and returns its id.
    private func write(_ text: String) async throws -> String {
        scripted.script(Backend.Endpoints.EntriesToday.self, [.failure(Backend.Failure(.offline))])
        await data.load()
        await data.send(text: text)
        try await waitUntil { data.today.value?.contains { $0.text == text } == true }
        return try #require(data.today.value?.first { $0.text == text }?.clientEntryId)
    }

    private func entry(_ id: String) throws -> Flows.Journal.Entry {
        try #require(data.today.value?.first { $0.clientEntryId == id })
    }

    private var source: Flows.ServerThreadSource {
        Flows.ServerThreadSource(threads: threads, fallback: Flows.EntriesThreadSource(data: data))
    }

    // MARK: The code

    @Test("subscription_required is its own failure: never retried, never unknown, kept by the store, named in a report")
    func theCode() throws {
        let body = try Backend.Coding.decoder.decode(Backend.ErrorBody.self, from: Fixtures.data("00", "error.subscription_required"))
        let failure = Backend.Failure(body)
        #expect(failure.kind == .subscriptionRequired)
        #expect(!failure.isRetryable)
        #expect(failure.flowFailure.kind == .subscriptionRequired && !failure.flowFailure.isRetryable)
        #expect(failure.flowFailure.message == body.message)
        // no policy sends it again
        for policy in [Backend.RetryPolicy.read(), .keyedWrite(), .never] {
            #expect(policy.retryDelay(after: failure, attempt: 1) { $0 } == nil)
        }
        #expect(!LiveThreads.stillWriting(failure) && !LiveJournalData.retriesReply(failure))
        // the store keeps it under its own code and reads it back
        #expect(failure.kind.code == "subscription_required")
        #expect(Backend.Failure.Kind(code: "subscription_required") == .subscriptionRequired)
        #expect(LiveJournalData.failure(code: "subscription_required").kind == .subscriptionRequired)
        // the outbox never sends such an item again
        #expect(Store.Outbox.outcome(of: failure, operation: .entryCreate) == .dead)
        // a report names the code on the request; the closed list of failure kinds has no word for it yet
        #expect(failure.kind.diagnosticsCode == .subscriptionRequired)
        #expect(Flows.Failure.Kind.subscriptionRequired.diagnosticsKind == .unknown)
    }

    // MARK: The gate

    @Test("the gate rises once for a reason, closes, and on a confirmed plan closes and asks again what was refused")
    func gateRules() {
        var asked = 0
        gate.whenUnlocked { asked += 1 }
        #expect(gate.raised == nil && gate.unlocks == 0)
        gate.raise(.reply)
        gate.raise(.asking)
        #expect(gate.raised == .reply, "a second raise while the plans are up changes nothing")
        gate.close()
        #expect(gate.raised == nil && asked == 0, "closing asks nothing again")
        gate.raise(.asking)
        gate.unlocked()
        #expect(gate.raised == nil && gate.unlocks == 1 && asked == 1)
    }

    @Test("leaving the plans over a page: a confirmed plan unlocks; plans that couldn't load only close")
    func settle() {
        gate.raise(.reply)
        PlansSheet.settle(.plansUnavailable, on: gate)
        #expect(gate.raised == nil && gate.unlocks == 0)
        gate.raise(.reply)
        PlansSheet.settle(.subscribed(.yearly), on: gate)
        #expect(gate.raised == nil && gate.unlocks == 1)
        gate.raise(.asking)
        PlansSheet.settle(.restored, on: gate)
        #expect(gate.unlocks == 2)
    }

    // MARK: The thread's reply door

    @Test("a message the person just sent, refused for want of a plan: sent and kept, one ask, the quiet line, the plans rise")
    func ownSendRaisesThePlans() async throws {
        let id = try await write("a thought worth a reply")
        scripted.script(Backend.Endpoints.JournalSend.self, [.success(landed(id))])
        scripted.script(Backend.Endpoints.ThreadReply.self, [.failure(needsPlan)])
        await outbox.drain(reason: .manual)
        try await waitUntil { (try? entry(id)).flatMap { threads.reply(for: $0) } == .needsPlan }

        #expect(try entry(id).delivery == .sent, "their words are sent and kept")
        #expect(try entry(id).text == "a thought worth a reply")
        #expect(gate.raised == .reply)
        #expect(try source.needsPlan(for: entry(id)))
        #expect(try source.retroWords(for: entry(id)) == nil, "no fixed line stands in for the reply")
        #expect(try !source.retroThinking(for: entry(id)))
        // never asked again by itself
        #expect(clock.pendingSleeps == 0)
        #expect(scripted.sent(Backend.Endpoints.ThreadReply.self).count == 1)
        #expect(scripted.sent(Backend.Endpoints.Conversation.self).isEmpty)
    }

    @Test("closed without a plan the line stays; once a plan is confirmed the reply is asked again and lands")
    func askedAgainAfterAPlan() async throws {
        let id = try await write("still here")
        scripted.script(Backend.Endpoints.JournalSend.self, [.success(landed(id))])
        scripted.script(Backend.Endpoints.ThreadReply.self, [.failure(needsPlan), .success(reply("now i can answer.", to: id))])
        await outbox.drain(reason: .manual)
        try await waitUntil { gate.raised == .reply }
        gate.close()
        #expect(try source.needsPlan(for: entry(id)))
        #expect(scripted.sent(Backend.Endpoints.ThreadReply.self).count == 1, "closing asks nothing")

        gate.unlocked()
        try await waitUntil { (try? entry(id)).flatMap { threads.reply(for: $0) } == .said("now i can answer.") }
        #expect(try !source.needsPlan(for: entry(id)))
        #expect(try source.retroWords(for: entry(id)) == "now i can answer.")
        let asks = scripted.sent(Backend.Endpoints.ThreadReply.self)
        #expect(asks.count == 2 && Set(asks.map(\.messageID)).count == 1, "the same message, asked again once")
        #expect(gate.raised == nil)
    }

    @Test("a look at the threads (background) that is refused never raises the plans: only the quiet line shows")
    func aLookNeverRaises() async throws {
        let list = try Backend.Coding.decoder.decode(Backend.Envelope<Backend.Endpoints.ThreadsList.Listed>.self, from: Fixtures.data("02", "threads.list"))
        let thread = try Backend.Coding.decoder.decode(Backend.Envelope<Backend.Endpoints.ThreadByID.Found>.self, from: Fixtures.data("02", "thread.get"))
        scripted.script(Backend.Endpoints.ThreadsList.self, [.success(list.data)])
        scripted.script(Backend.Endpoints.ThreadByID.self, [.success(thread.data)])
        scripted.script(Backend.Endpoints.ThreadReply.self, [.failure(needsPlan)])
        // the fixture's message whose reply is still pending: the look asks the door about it
        let pending = Flows.Journal.Entry(
            local: "00000000-0000-4000-8000-000000000913", kind: .typed, text: "x",
            createdAt: thread.data.messages[0].createdAt.addingTimeInterval(16 * 60), day: "2026-11-14", delivery: .sent
        )
        await threads.refresh(covering: [pending])
        try await waitUntil { threads.reply(for: pending) == .needsPlan }
        #expect(gate.raised == nil, "background work never raises the page")
        #expect(scripted.sent(Backend.Endpoints.ThreadReply.self).count == 1)
    }

    // MARK: The old reply door

    @Test("the old reply door refused for want of a plan: the quiet line in place of the fixed line, the plans rise, asked again after a plan")
    func oldDoor() async throws {
        let id = try await write("before threads")
        scripted.script(Backend.Endpoints.JournalSend.self, [
            .failure(Backend.Failure(.upstreamUnavailable, message: "try again soon", fromServer: true)),
        ])
        let created = try Backend.Coding.decoder.decode(
            Backend.Envelope<Backend.Endpoints.CreateEntry.Created>.self, from: Fixtures.data("02", "entry.create.response")
        )
        scripted.script(Backend.Endpoints.CreateEntry.self, [.success(created.data)])
        scripted.script(Backend.Endpoints.Conversation.self, [.failure(needsPlan), .success(.init(reply: .init(text: "an old-door reply.")))])
        await outbox.drain(reason: .manual)
        try await waitUntil { data.retroNeedsPlan(for: id) }

        #expect(gate.raised == .reply)
        #expect(try entry(id).delivery == .sent)
        #expect(try source.needsPlan(for: entry(id)))
        #expect(scripted.sent(Backend.Endpoints.Conversation.self).count == 1, "never asked again by itself")
        // the thread shows the quiet line, not the fixed acknowledgement
        let sent = try entry(id)
        let items = JournalViewModel.items(
            entries: [sent], acknowledgement: { _ in "noted." }, guess: nil, showsReplies: true, needsPlan: { $0 == id }
        )
        let mine = try entry(id).id
        #expect(items.map(\.id) == [mine, "plan-\(mine)"])

        gate.unlocked()
        try await waitUntil { data.reply(for: id) == "an old-door reply." }
        #expect(!data.retroNeedsPlan(for: id))
        #expect(scripted.sent(Backend.Endpoints.Conversation.self).count == 2)
    }

    // MARK: The thread's items and the words

    @Test("the thread: a message whose reply needs a plan is followed by one quiet line, never dots, a fixed line or nothing")
    func threadItems() {
        let sent = Flows.Journal.Entry(local: "a", kind: .typed, text: "mine", createdAt: now, day: "2026-10-21", delivery: .sent)
        let waiting = Flows.Journal.Entry(
            local: "b", kind: .typed, text: "not yet", createdAt: now.addingTimeInterval(60), day: "2026-10-21", delivery: .waiting
        )
        let items = JournalViewModel.items(
            entries: [sent, waiting], acknowledgement: { _ in "noted." }, guess: nil, showsReplies: true,
            thinking: { _ in false }, needsPlan: { _ in true }
        )
        #expect(items == [.mine(sent), .needsPlan(after: sent.id), .mine(waiting)], "only a sent message has the line")
        // still writing wins: dots, then whatever the door says
        let thinking = JournalViewModel.items(
            entries: [sent], acknowledgement: { _ in nil }, guess: nil, showsReplies: true, thinking: { _ in true }, needsPlan: { _ in true }
        )
        #expect(thinking == [.mine(sent), .thinking(after: sent.id)])
    }

    @Test("the words are plain, lowercase and have no em dash; asking You says its own line")
    func words() {
        let lines = Flows.PlanGate.Reason.allLines + [JournalPlanLine.spoken, Flows.Failure.subscriptionRequired.searchLine]
        for line in lines {
            #expect(line == line.lowercased() && !line.contains("—") && !line.contains("–"), "\(line)")
        }
        #expect(Flows.PlanGate.Reason.reply.headline == "retro replies with a plan.")
        #expect(Flows.PlanGate.Reason.asking.headline == "retro answers with a plan.")
        #expect(Flows.PlanGate.Reason.reply.line == "everything you wrote is still here.")
        #expect(Flows.Failure.subscriptionRequired.searchLine == "retro answers with a plan.")
        #expect(!Flows.Failure.subscriptionRequired.canRetrySearch, "try again can't help; the plans can")
    }
}
