import Foundation
@testable import Retrospect
import Testing

/// 24b (changes 5, 6, 36): the journal on the threads doors. Sends go to `POST /v2/journal/messages` with the
/// entry's own key (offline-safe, retried with the same key), Retro's reply comes from the thread's reply door
/// (thinking while it writes, nothing when it is silent), topic breaks come from the server, a delete calls the
/// entry's door, and before 041 the journal works exactly as before threads with no error.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct LiveThreadsTests {
    typealias Message = Backend.Threads.Message
    typealias Sent = Backend.Endpoints.JournalSend.Sent

    private let now = Date(timeIntervalSince1970: 1_792_591_200)
    private let scripted = ScriptedBackend()
    private let clock = TestClock()
    private let reachability = StreamingReachability()
    private let ledger = Store.ThreadLedger()
    private let outbox: Store.Outbox
    private let threads: LiveThreads
    private let data: LiveJournalData

    init() throws {
        let database = try Store.LocalDatabase.inMemory()
        let now = now
        let log = Platform.Log.Recorder()
        outbox = Store.Outbox(
            database: database, sender: Store.ClientSender(client: scripted, threads: ledger), now: { now }, timeZone: { .gmt },
            jitter: { $0 }, pick: { _ in 0 }, sleep: { _ in try await Task.sleep(for: .seconds(3600)) }, log: log
        )
        threads = LiveThreads(client: scripted, ledger: ledger, clock: clock)
        data = LiveJournalData(
            repository: Platform.Repositories.Journal(database: database, client: scripted, now: { now }, timeZone: { .gmt }),
            outbox: outbox, reachability: reachability, now: { now }, timeZone: { .gmt },
            clock: clock, conversation: scripted, threads: threads
        )
    }

    // MARK: Helpers

    private func waitUntil(_ condition: () -> Bool) async throws {
        while !condition() {
            try Task.checkCancellation()
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    private func person(_ id: String, thread: String, position: Int, state: Message.ReplyState) -> Message {
        Message(
            id: id, threadId: thread, position: position, role: .person, text: "words", createdAt: now, day: "2026-10-21",
            reading: .read, replyState: state, replyTo: nil
        )
    }

    private func retro(_ text: String, to id: String, thread: String, position: Int, cites: [String] = []) -> Message {
        Message(
            id: UUID().uuidString.lowercased(), threadId: thread, position: position, role: .retro, text: text, createdAt: now,
            day: "2026-10-21", reading: nil, replyState: nil, replyTo: id,
            used: cites.map { Flows.Journal.SourceRef(kind: .entry, id: $0, label: nil) }
        )
    }

    /// The threads door's own answer before 041: the contract's error body, from our server.
    private let noThreadsYet = Backend.Failure(.upstreamUnavailable, message: "try again soon", fromServer: true)

    /// The door's answer to a send, for whatever id the outbox gave the message.
    private func landed(
        thread: String? = nil, starts: Bool = false, reason: Backend.Threads.Break.Reason = .first, entry: String? = nil
    ) -> (String) -> Sent {
        { id in
            let thread = thread ?? id
            return Sent(
                message: Message(
                    id: id, threadId: thread, position: 1, role: .person, text: "words", createdAt: now, day: "2026-10-21",
                    reading: .waiting, replyState: .notAsked, replyTo: nil, entryId: entry
                ),
                thread: .init(id: thread, startsThread: starts, break: .init(reason: reason, at: now))
            )
        }
    }

    /// Writes one entry on the phone (nothing sent yet) and returns its id.
    private func write(_ text: String) async throws -> String {
        scripted.script(Backend.Endpoints.EntriesToday.self, [.failure(Backend.Failure(.offline))])
        await data.load()
        await data.send(text: text)
        try await waitUntil { data.today.value?.contains { $0.text == text } == true }
        return try #require(data.today.value?.first { $0.text == text }?.clientEntryId)
    }

    private func sendAndDeliver(_ text: String, answer: @escaping (String) -> Sent) async throws -> String {
        let id = try await write(text)
        scripted.script(Backend.Endpoints.JournalSend.self, [.success(answer(id))])
        await outbox.drain(reason: .manual)
        try await waitUntil { data.today.value?.first { $0.clientEntryId == id }?.delivery == .sent }
        return id
    }

    private func entry(_ id: String) throws -> Flows.Journal.Entry {
        try #require(data.today.value?.first { $0.clientEntryId == id })
    }

    private func replyOf(_ id: String) -> LiveThreads.Reply? {
        (try? entry(id)).flatMap { threads.reply(for: $0) }
    }

    private var source: Flows.ServerThreadSource {
        Flows.ServerThreadSource(threads: threads, fallback: Flows.EntriesThreadSource(data: data))
    }

    // MARK: Sending

    @Test("a send goes to the threads door once, keyed by the entry's own id; the reply door is asked in its thread")
    func sendThenReply() async throws {
        let id = try await write("back from the dentist")
        scripted.script(Backend.Endpoints.JournalSend.self, [.success(landed()(id))])
        scripted.script(Backend.Endpoints.ThreadReply.self, [.success(.init(reply: retro("glad it went fine.", to: id, thread: id, position: 2)))])
        await outbox.drain(reason: .manual)
        try await waitUntil { replyOf(id) == .said("glad it went fine.") }

        let sent = scripted.sent(Backend.Endpoints.JournalSend.self)
        #expect(sent.count == 1)
        #expect(sent.first?.idempotencyKey?.uuidString.lowercased() == id)
        #expect(sent.first?.content.clientMessageId == id)
        #expect(scripted.sent(Backend.Endpoints.CreateEntry.self).isEmpty)
        #expect(scripted.sent(Backend.Endpoints.Conversation.self).isEmpty, "never the old reply door for a threaded message")
        #expect(ledger.landing(for: id)?.threadID == id)
        let asks = scripted.sent(Backend.Endpoints.ThreadReply.self)
        #expect(asks.count == 1)
        #expect(asks.first?.threadID == id && asks.first?.messageID.uuidString.lowercased() == id)
        #expect(asks.first?.idempotencyKey == asks.first?.messageID)
        #expect(try source.retroWords(for: entry(id)) == "glad it went fine.")
        #expect(try !source.retroThinking(for: entry(id)))
    }

    @Test("offline, the send waits on the phone; back online it goes once with the same key, and a retry keeps the key")
    func offlineQueueIsIdempotent() async throws {
        let id = try await write("written on the train")
        scripted.script(Backend.Endpoints.JournalSend.self, [.failure(Backend.Failure(.offline))])
        await outbox.drain(reason: .manual)
        #expect(try entry(id).delivery != .sent)
        #expect(try source.retroWords(for: entry(id)) == nil, "nothing from Retro before the message is sent")

        scripted.script(Backend.Endpoints.JournalSend.self, [.success(landed()(id))])
        scripted.script(Backend.Endpoints.ThreadReply.self, [.success(.init(reply: nil))])
        await outbox.drain(reason: .manual)
        try await waitUntil { (try? entry(id))?.delivery == .sent }

        let keys = scripted.sent(Backend.Endpoints.JournalSend.self).map { $0.idempotencyKey?.uuidString.lowercased() }
        #expect(keys == [id, id])
        let bodies = scripted.sent(Backend.Endpoints.JournalSend.self).map(\.content)
        #expect(bodies.first == bodies.last, "the same body every attempt")
    }

    @Test("a reply stored silent shows nothing at all: no words, no dots, no fixed line, no failure")
    func silentReply() async throws {
        scripted.script(Backend.Endpoints.ThreadReply.self, [.success(.init(reply: nil))])
        let id = try await sendAndDeliver("just a note", answer: landed())
        try await waitUntil { replyOf(id) == .silent }

        #expect(try source.retroWords(for: entry(id)) == "")
        #expect(try !source.retroThinking(for: entry(id)))
        let model = JournalViewModel(data: data, today: "2026-10-21")
        model.threadSource = source
        #expect(!model.thread.contains {
            if case .retro = $0 {
                true
            } else {
                false
            }
        })
        #expect(!model.thread.contains {
            if case .thinking = $0 {
                true
            } else {
                false
            }
        })
        #expect(model.failure == nil)
    }

    @Test("still writing (the door's timeout) keeps the dots and asks again later with the same key")
    func stillWritingAsksAgain() async throws {
        scripted.script(Backend.Endpoints.ThreadReply.self, [
            .failure(Backend.Failure(.upstreamTimeout)),
            .success(.init(reply: Message(
                id: UUID().uuidString.lowercased(), threadId: "t", position: 2, role: .retro, text: "here.", createdAt: now,
                day: "2026-10-21", reading: nil, replyState: nil, replyTo: nil
            ))),
        ])
        let id = try await sendAndDeliver("slow one", answer: landed())
        try await waitUntil { clock.pendingSleeps == 1 }
        #expect(try source.retroThinking(for: entry(id)))
        clock.advance(by: LiveThreads.replyWait)
        try await waitUntil { replyOf(id) == .said("here.") }
        let asks = scripted.sent(Backend.Endpoints.ThreadReply.self)
        #expect(asks.count == 2 && Set(asks.map(\.messageID)).count == 1)
    }

    // MARK: Before 041

    @Test("no threads yet (041 not applied): the send goes the old way with the same key, the old reply door answers, no error")
    func fallsBackWhenUnavailable() async throws {
        let id = try await write("before threads")
        scripted.script(Backend.Endpoints.JournalSend.self, [.failure(noThreadsYet)])
        let created = try Backend.Coding.decoder.decode(
            Envelope<Backend.Endpoints.CreateEntry.Created>.self,
            from: Fixtures.data("02", "entry.create.response")
        )
        scripted.script(Backend.Endpoints.CreateEntry.self, [.success(created.data)])
        scripted.script(Backend.Endpoints.Conversation.self, [.success(.init(reply: .init(text: "an old-door reply.")))])
        await outbox.drain(reason: .manual)
        try await waitUntil { (try? entry(id))?.delivery == .sent }

        #expect(scripted.sent(Backend.Endpoints.CreateEntry.self).first?.idempotencyKey?.uuidString.lowercased() == id)
        #expect(!ledger.usesThreads)
        try await waitUntil { data.reply(for: id) != nil }
        #expect(try source.retroWords(for: entry(id)) == "an old-door reply.")
        #expect(scripted.sent(Backend.Endpoints.ThreadReply.self).isEmpty)
        #expect(data.today.value != nil)
        // M2 (#391's entryId): the old door names the entry, so the brain reuses it and a delete leaves nothing behind
        #expect(scripted.sent(Backend.Endpoints.Conversation.self).first?.content.entryId == created.data.entry.id.lowercased())
    }

    @Test("a gateway's bare 502 on the threads door is a retry of the same send, never a switch to the old path (review M1)")
    func gatewayBlipIsARetry() async throws {
        let id = try await write("through a blip")
        scripted.script(Backend.Endpoints.JournalSend.self, [.failure(Backend.Failure(.upstreamUnavailable))])
        await outbox.drain(reason: .manual)

        #expect(ledger.usesThreads, "threads stay on")
        #expect(scripted.sent(Backend.Endpoints.CreateEntry.self).isEmpty, "never sent the old way")
        #expect(scripted.sent(Backend.Endpoints.Conversation.self).isEmpty)
        #expect(try entry(id).delivery != .sent)
        // and a look at the threads that meets the same blip keeps what is known
        scripted.script(Backend.Endpoints.ThreadsList.self, [.failure(Backend.Failure(.upstreamUnavailable))])
        let waiting = try entry(id)
        await threads.refresh(covering: [waiting])
        #expect(threads.available != false && ledger.usesThreads)
    }

    @Test("041 appears mid-session: the old-path message keeps its old-door reply; the next send is threaded; nothing is asked twice")
    func threadsAppearMidSession() async throws {
        // before 041: the old way, the old door asked once
        let first = try await write("before the switch")
        scripted.script(Backend.Endpoints.JournalSend.self, [.failure(noThreadsYet)])
        let created = try Backend.Coding.decoder.decode(
            Envelope<Backend.Endpoints.CreateEntry.Created>.self,
            from: Fixtures.data("02", "entry.create.response")
        )
        scripted.script(Backend.Endpoints.CreateEntry.self, [.success(created.data)])
        scripted.script(Backend.Endpoints.Conversation.self, [.success(.init(reply: .init(text: "old-door words.")))])
        await outbox.drain(reason: .manual)
        try await waitUntil { data.reply(for: first) != nil }
        #expect(!ledger.usesThreads)

        // 041 is applied: a look finds threads, and shows the first message placed with no thread reply asked
        let thread = "00000000-0000-4000-8000-0000000009b1"
        let summary = Backend.Threads.Summary(
            id: thread, title: nil, lastActivityAt: .distantFuture, messageCount: 1, legacy: false, break: .init(reason: .first, at: now)
        )
        scripted.script(Backend.Endpoints.ThreadsList.self, [.success(.init(threads: [summary], nextCursor: nil))])
        scripted.script(Backend.Endpoints.ThreadByID.self, [
            .success(.init(thread: summary, messages: [person(first, thread: thread, position: 1, state: .notAsked)])),
        ])
        let sentOldWay = try entry(first)
        await threads.refresh(covering: [sentOldWay])
        #expect(ledger.usesThreads, "threads are back on")
        #expect(scripted.sent(Backend.Endpoints.ThreadReply.self).isEmpty, "never the thread door for a message the old door answered")

        // the next send goes to the thread door, and only it is asked there
        scripted.script(Backend.Endpoints.ThreadReply.self, [.success(.init(reply: nil))])
        let second = try await sendAndDeliver("after the switch", answer: landed())
        try await waitUntil { replyOf(second) == .silent }
        #expect(scripted.sent(Backend.Endpoints.ThreadReply.self).map { $0.messageID.uuidString.lowercased() } == [second])
        #expect(scripted.sent(Backend.Endpoints.Conversation.self).count == 1)
        #expect(!ledger.claimAsk(first, via: .threadDoor) && !ledger.claimAsk(second, via: .oldDoor))
    }

    @Test("no threads yet: a look at the threads turns them off quietly and breaks fall back to the gap rule")
    func unavailableKeepsTheStopgap() async {
        scripted.script(Backend.Endpoints.ThreadsList.self, [.failure(noThreadsYet)])
        let early = Flows.Journal.Entry(local: "a", kind: .typed, text: "a", createdAt: now, day: "2026-10-21", delivery: .sent)
        let late = Flows.Journal.Entry(
            local: "b", kind: .typed, text: "b", createdAt: now.addingTimeInterval(4 * 3600), day: "2026-10-21", delivery: .sent
        )
        await threads.refresh(covering: [early, late])
        #expect(threads.available == false)
        #expect(!ledger.usesThreads)
        #expect(Flows.ServerTopicBreaks(threads: threads).opensTopic([early, late]) == ["b"])
    }

    // MARK: Reading threads and topic breaks

    @Test("a look reads today's threads: replies, silence, a swept reply, what is still being written, and the server's breaks")
    func refreshReadsThreads() async throws {
        let list = try Backend.Coding.decoder.decode(Envelope<Backend.Endpoints.ThreadsList.Listed>.self, from: Fixtures.data("02", "threads.list"))
        let thread = try Backend.Coding.decoder.decode(Envelope<Backend.Endpoints.ThreadByID.Found>.self, from: Fixtures.data("02", "thread.get"))
        scripted.script(Backend.Endpoints.ThreadsList.self, [.success(list.data)])
        scripted.script(Backend.Endpoints.ThreadByID.self, [.success(thread.data)])
        scripted.hold(Backend.Endpoints.ThreadReply.self, behind: Gate())
        func sent(_ last: Int, minutes: Double) -> Flows.Journal.Entry {
            Flows.Journal.Entry(
                local: String(format: "00000000-0000-4000-8000-000000000%03d", last), kind: .typed, text: "x",
                createdAt: thread.data.messages[0].createdAt.addingTimeInterval(minutes * 60), day: "2026-11-14", delivery: .sent
            )
        }
        let (first, silent, pending, swept) = (sent(911, minutes: 0), sent(912, minutes: 7), sent(913, minutes: 16), sent(915, minutes: 18))
        await threads.refresh(covering: [first, silent, pending, swept])

        #expect(threads.reply(for: first) == .said("glad it went better than you feared."))
        #expect(threads.reply(for: silent) == .silent)
        #expect(threads.reply(for: swept) == .silent, "a reply swept after a delete leaves nothing")
        #expect(threads.reply(for: pending) == .thinking)
        try await waitUntil { scripted.sent(Backend.Endpoints.ThreadReply.self).count == 1 }
        #expect(scripted.sent(Backend.Endpoints.ThreadReply.self).first?.messageID.uuidString.lowercased() == pending.clientEntryId)
        #expect(scripted.sent(Backend.Endpoints.ThreadByID.self).map(\.id) == [list.data.threads[0].id], "never an old entry's legacy thread")
        // the server's break (topic) before the thread's first message; its 7- and 9-minute gaps never break
        let previous = Flows.Journal.Entry(
            local: "earlier", kind: .typed, text: "y", createdAt: first.createdAt.addingTimeInterval(-600), day: "2026-11-14", delivery: .sent
        )
        #expect(Flows.ServerTopicBreaks(threads: threads).opensTopic([previous, first, silent, pending, swept]) == [first.id])
        // the server placed it, so a 3 h gap the stopgap would break on doesn't, and an unplaced one still does
        let later = Flows.Journal.Entry(
            local: "phone-only", kind: .typed, text: "z", createdAt: swept.createdAt.addingTimeInterval(4 * 3600), day: "2026-11-14",
            delivery: .waiting
        )
        #expect(Flows.ServerTopicBreaks(threads: threads).opensTopic([first, silent, later]) == ["phone-only"])
        threads.stop()
    }

    @Test("a thread begun by a gap draws the divider before the message that started it, from the send's own answer")
    func sendBreakIsTheServers() async throws {
        scripted.script(Backend.Endpoints.ThreadReply.self, [.success(.init(reply: nil))])
        let id = try await sendAndDeliver("a new day", answer: landed(starts: true, reason: .gap))
        #expect(try threads.opensTopic(entry(id)))
        let manual = try await sendAndDeliver("into a named thread", answer: landed(starts: true, reason: .manual))
        #expect(try !threads.opensTopic(entry(manual)), "only gap and topic draw the divider")
    }

    // MARK: Delete

    @Test("deleting a message calls the entry's delete door with the server's id, and the replies that cited it go on the next look")
    func deleteSweepsCitingReplies() async throws {
        let thread = "00000000-0000-4000-8000-0000000009aa"
        let keep = "00000000-0000-4000-8000-0000000009ab"
        let gone = "00000000-0000-4000-8000-0000000009ac"
        func listed(_ ids: [String]) throws -> Backend.Endpoints.EntriesToday.Today {
            try .init(date: "2026-10-21", entries: ids.map {
                try JSONDecoder.contract.decode(Flows.Journal.Entry.self, from: Self.serverJSON(id: "srv-\($0)", client: $0))
            })
        }
        let summary = Backend.Threads.Summary(
            id: thread, title: nil, lastActivityAt: .distantFuture, messageCount: 3, legacy: false, break: .init(reason: .first, at: now)
        )
        try scripted.script(Backend.Endpoints.EntriesToday.self, [.success(listed([gone, keep])), .success(listed([keep]))])
        scripted.script(
            Backend.Endpoints.ThreadsList.self,
            [.success(.init(threads: [summary], nextCursor: nil)), .success(.init(threads: [summary], nextCursor: nil))]
        )
        scripted.script(Backend.Endpoints.ThreadByID.self, [
            .success(.init(thread: summary, messages: [
                person(gone, thread: thread, position: 1, state: .done), retro("about that.", to: gone, thread: thread, position: 2),
                person(keep, thread: thread, position: 3, state: .done),
                retro("as you said before.", to: keep, thread: thread, position: 4, cites: ["srv-\(gone)"]),
            ])),
            // after the delete the read of the thread fails (L2): the citing reply must already be gone
            .failure(Backend.Failure(.internal)),
        ])
        scripted.script(Backend.Endpoints.DeleteEntry.self, [.success(.init(deleted: true))])
        await data.load()
        try await waitUntil { replyOf(keep) == .said("as you said before.") }

        #expect(await data.delete(id: gone) == .done)
        #expect(scripted.sent(Backend.Endpoints.DeleteEntry.self).map(\.id) == ["srv-\(gone)"])
        #expect(data.today.value?.contains { $0.clientEntryId == gone } == false)
        #expect(try threads.reply(for: entry(keep)) == .silent, "silenced at once from what it cited (M2), not by the failed read")
        #expect(try source.retroWords(for: entry(keep)) == "", "the citing reply is gone; nothing shows, never a tombstone")
    }

    @Test("a message sent through the threads door is deleted by the entry id its send brought, with no list of its day (an earlier day's message)")
    func deleteNeedsNoListOfTheDay() async throws {
        let server = "00000000-0000-4000-8000-0000000009ae"
        scripted.script(Backend.Endpoints.ThreadReply.self, [.success(.init(reply: nil))])
        // the day's list never brings this entry (as for any day but today): only the send's own answer names it
        let id = try await sendAndDeliver("written on an earlier day", answer: landed(entry: server))
        scripted.script(Backend.Endpoints.DeleteEntry.self, [.success(.init(deleted: true))])
        #expect(await data.delete(id: id) == .done)
        #expect(scripted.sent(Backend.Endpoints.DeleteEntry.self).map(\.id) == [server])
        #expect(scripted.sent(Backend.Endpoints.EntryByID.self).isEmpty, "the phone's own id is never looked up as a server id")
        #expect(data.today.value?.contains { $0.clientEntryId == id } == false)
    }

    @Test("a delete the server refuses leaves the entry where it was")
    func failedDeleteKeepsTheEntry() async throws {
        let id = "00000000-0000-4000-8000-0000000009ad"
        let today = try Backend.Endpoints.EntriesToday.Today(
            date: "2026-10-21", entries: [JSONDecoder.contract.decode(Flows.Journal.Entry.self, from: Self.serverJSON(id: "srv-1", client: id))]
        )
        scripted.script(Backend.Endpoints.EntriesToday.self, [.success(today)])
        scripted.script(Backend.Endpoints.ThreadsList.self, [.failure(Backend.Failure(.offline))])
        scripted.script(Backend.Endpoints.DeleteEntry.self, [.failure(Backend.Failure(.upstreamUnavailable))])
        await data.load()
        #expect(await data.delete(id: id) != .done)
        #expect(data.today.value?.contains { $0.clientEntryId == id } == true)
    }

    // MARK: Support

    private struct Envelope<Payload: Decodable>: Decodable {
        let data: Payload
    }

    private static func serverJSON(id: String, client: String) -> Data {
        Data("""
        {"id":"\(id)","clientEntryId":"\(client)","kind":"typed","text":"words","createdAt":"2026-10-21T08:00:00.000Z",\
        "day":"2026-10-21","reading":"read"}
        """.utf8)
    }
}

/// The brain's citation kinds list (contract 02 fixture `citation-kinds.json`, from T-threads): a list, not a door.
struct CitationKindsFixture: Decodable {
    let kinds: [String]
}
