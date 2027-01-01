//
//  LiveThreads.swift
//  24b (changes 5, 6, 36 · F120 F137): the journal wired to the threads doors (contract 02 §2b). Your words still
//  reach the thread as today's entries (the outbox, the store, `GET /v2/entries/today`); what this adds is what the
//  server knows about the thread around them: Retro's real reply to each message, whether Retro is still writing
//  it (the thinking dots), a reply stored silent (nothing at all, never an error), and where the server says a new
//  topic began (`startsThread` with a `gap` or `topic` break). Retro's words are only ever shown as Retro's, plain
//  on the page: never as yours, never as something to cite, never fed back anywhere (M7).
//
//  Before migration 041 is on the server the doors answer `upstream_unavailable`: `available` turns false and the
//  journal behaves exactly as before threads (the fixed line, the old reply door, the 3 h stopgap), with no error.
//
import Foundation
import Observation

@MainActor
@Observable
final class LiveThreads {
    typealias Journal = Flows.Journal

    /// What Retro has said after one of your messages.
    enum Reply: Equatable {
        /// Retro is still writing it: the thinking dots.
        case thinking
        case said(String)
        /// Retro chose to say nothing, or what it said is gone: nothing at all.
        case silent
        /// PW.everyone: the server refused the reply for want of a plan (contract 01 §8): a quiet line that opens
        /// the plans stands where the reply would be. The message itself is sent and kept.
        case needsPlan
    }

    /// Whether the server has threads: nil until asked, false before 041 (the journal then works as before).
    private(set) var available: Bool?
    /// Retro's reply by message id (lowercase).
    private(set) var replies: [String: Reply] = [:]
    /// The messages the server placed in a thread from this person's journal (not an old entry's one-message thread).
    private(set) var placed: Set<String> = []
    /// The placed messages that open a thread begun by a long gap or a change of topic: the quiet divider goes before them.
    private(set) var opens: Set<String> = []
    @ObservationIgnored private var threadOf: [String: String] = [:]
    /// The entries each shown reply rests on (by the message it answers), so a delete silences a citing reply at once.
    @ObservationIgnored private var cites: [String: Set<String>] = [:]
    @ObservationIgnored private var asking: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private(set) var stopped = false
    @ObservationIgnored let client: any Backend.Sending
    @ObservationIgnored let ledger: Store.ThreadLedger
    @ObservationIgnored private let clock: any Clock<Duration>
    /// PW.everyone: where "show the plans" is said; set by the person's stack, nil in tests that don't need it.
    @ObservationIgnored var planGate: Flows.PlanGate?

    /// While Retro is still writing (the door's `upstream_timeout`), how long to wait before asking again, and how
    /// many asks in all; past that the fixed line shows until the next look.
    /// B113: a slow reply can take up to 300 s, and the door answers `upstream_timeout` (retry after at most 20 s) until
    /// then: 17 asks, 20 s apart, wait 320 s in all, so the app keeps asking by itself until the reply lands.
    /// A19: 20 s is the wait only when the door gave none; its `retryAfterSeconds` is used when it did (`ReplyPacing`).
    static let replyWait: Duration = .seconds(20)
    static let replyAsks = 17
    /// All the waiting one reply gets before the fixed line shows until the next look: 320 s.
    static let replyBudget: Duration = replyWait * (replyAsks - 1)
    /// How many of the newest threads a look reads (the journal shows today; today's threads are the newest).
    static let threadsRead = 6

    init(client: any Backend.Sending, ledger: Store.ThreadLedger, clock: any Clock<Duration> = ContinuousClock()) {
        self.client = client
        self.ledger = ledger
        self.clock = clock
    }

    func stop() {
        stopped = true
        asking.values.forEach { $0.cancel() }
        asking = [:]
    }

    // MARK: What the page reads

    /// A message is named by the phone's id when it was sent from a phone, else by the entry's own id.
    static func keys(_ entry: Journal.Entry) -> [String] {
        [entry.clientEntryId, entry.serverId].compactMap { $0?.lowercased() }
    }

    func reply(for entry: Journal.Entry) -> Reply? {
        Self.keys(entry).lazy.compactMap { self.replies[$0] }.first
    }

    func isPlaced(_ entry: Journal.Entry) -> Bool {
        Self.keys(entry).contains { placed.contains($0) }
    }

    func opensTopic(_ entry: Journal.Entry) -> Bool {
        Self.keys(entry).contains { opens.contains($0) }
    }

    // MARK: Sends

    /// A message this phone sent has reached the server. True when it went to a thread: Retro is asked about it
    /// there. False when it went the old way (no threads yet): the caller keeps today's reply path.
    func adopt(_ messageID: String) -> Bool {
        guard !stopped, let landing = ledger.landing(for: messageID) else { return false }
        let key = messageID.lowercased()
        available = true
        place(key, thread: landing.threadID, divider: landing.startsThread && landing.drawsDivider)
        // the person just sent this: if the reply needs a plan, the plans rise for it
        ask(key, own: true)
        return true
    }

    /// The entry was deleted: nothing of its thread state stays (its replies are swept by the server), and a reply to
    /// another message that cited it says nothing from now on, before the next look confirms the sweep (review M2, L2).
    func forget(serverID: String, localID: String?) {
        let gone = Set([localID, serverID].compactMap { $0?.lowercased() })
        for (key, cited) in cites where !cited.isDisjoint(with: gone) {
            replies[key] = .silent
            cites[key] = nil
        }
        for key in gone {
            asking.removeValue(forKey: key)?.cancel()
            replies[key] = nil
            placed.remove(key)
            opens.remove(key)
            threadOf[key] = nil
            cites[key] = nil
            ledger.forget(key)
        }
    }

    // MARK: Reading the threads

    /// Looks at the newest threads for today's sent entries: Retro's replies (a swept one is gone), what is still
    /// being written, and where topics break. Asks for a reply that was never asked for (contract: "again when the
    /// thread is opened"). Offline or a failure keeps what is known; no threads yet turns them off quietly.
    func refresh(covering entries: [Journal.Entry]) async {
        guard !stopped else { return }
        let wanted = Set(entries.filter { $0.delivery == .sent }.flatMap(Self.keys))
        let listed: Backend.Endpoints.ThreadsList.Listed
        do {
            listed = try await client.send(Backend.Endpoints.ThreadsList(limit: Self.threadsRead))
        } catch let failure as Backend.Failure where failure.kind == .upstreamUnavailable && failure.fromServer {
            // the door's own answer: no threads yet (041). A gateway's bare 502 only keeps what is known (review M1)
            guard !stopped else { return }
            available = false
            ledger.markUnavailable()
            return
        } catch {
            return
        }
        guard !stopped, !Task.isCancelled else { return }
        available = true
        ledger.markAvailable()
        let ids = Self.threadsToRead(listed.threads, entries: entries, wanted: wanted)
        // A6: today's threads are read side by side, not one after another (each costs a round trip)
        let found = await fetch(ids)
        guard !stopped, !Task.isCancelled else { return }
        var seen: Set<String> = []
        for id in ids {
            guard let thread = found[id] else { continue }
            seen.formUnion(read(thread, asking: wanted))
            if wanted.isSubset(of: seen) {
                break
            }
        }
    }

    /// The listed threads worth reading for `entries`, newest activity first.
    private static func threadsToRead(_ listed: [Backend.Threads.Summary], entries: [Journal.Entry], wanted: Set<String>) -> [String] {
        let earliest = entries.map(\.createdAt).min()
        var ids: [String] = []
        for summary in listed where !summary.legacy {
            // newest activity first: once a thread ended before today's first entry, so did every one after it
            if let earliest, summary.lastActivityAt < earliest.addingTimeInterval(-clockSlack) {
                break
            }
            ids.append(summary.id)
        }
        // nothing sent today to look for: the newest thread alone says what there is to say
        return wanted.isEmpty ? Array(ids.prefix(1)) : ids
    }

    private func fetch(_ ids: [String]) async -> [String: Backend.Endpoints.ThreadByID.Found] {
        let client = client
        return await withTaskGroup(of: (String, Backend.Endpoints.ThreadByID.Found?).self) { group in
            for id in ids {
                group.addTask { await (id, try? client.send(Backend.Endpoints.ThreadByID(id: id))) }
            }
            var found: [String: Backend.Endpoints.ThreadByID.Found] = [:]
            for await (id, thread) in group {
                found[id] = thread
            }
            return found
        }
    }

    /// The phone's clock and the server's may differ a little.
    private static let clockSlack: TimeInterval = 120

    /// One thread's messages into what the page shows; the keys of its messages.
    private func read(_ found: Backend.Endpoints.ThreadByID.Found, asking wanted: Set<String>) -> Set<String> {
        var answers: [String: Backend.Threads.Message] = [:]
        for message in found.messages where message.role == .retro {
            if let to = message.replyTo?.lowercased(), answers[to] == nil {
                answers[to] = message
            }
        }
        var keys: Set<String> = []
        for message in found.messages where message.role == .person {
            let key = message.id.lowercased()
            keys.insert(key)
            place(key, thread: found.thread.id, divider: message.position == 1 && found.thread.break.drawsDivider)
            if let answer = answers[key] {
                stopAsking(key)
                note(answer, for: key)
                continue
            }
            switch message.replyState {
            case .done?, .silent?:
                // silent, or a reply the server swept because what it quoted was deleted: nothing shows
                stopAsking(key)
                replies[key] = .silent
            case .pending?:
                // still being written: the dots, while the door is asked (never when the old door already was)
                ask(key)
            case .notAsked?:
                // only a message this phone sent to the thread door this session (review M1, L3): never one the old
                // door was asked about, nor one sent from another device
                if wanted.contains(key), ledger.landing(for: key) != nil {
                    ask(key)
                }
            case .unknown?, nil:
                break
            }
        }
        return keys
    }

    private func place(_ key: String, thread: String, divider: Bool) {
        threadOf[key] = thread
        placed.insert(key)
        if divider {
            opens.insert(key)
        } else {
            opens.remove(key)
        }
    }

    // MARK: Retro's reply

    /// Asks for Retro's reply to one message, once at a time. The door answers once per message whatever the key,
    /// so asking again (a retry, another look, another launch) never makes a second reply.
    /// `own` is true only for a message the person sent just now (PW.everyone): a refusal for want of a plan then
    /// raises the plans. A look at the threads asks with `own` false, so background work never raises anything.
    private func ask(_ key: String, own: Bool = false) {
        guard !stopped, asking[key] == nil, let thread = threadOf[key], let id = UUID(uuidString: key),
              ledger.claimAsk(key, via: .threadDoor)
        else { return }
        switch replies[key] {
        case .said?, .silent?: return
        // asked again quietly on a later look: the line about plans stays until the door answers otherwise
        case .needsPlan?: break
        case .thinking?, nil: replies[key] = .thinking
        }
        asking[key] = Task { [weak self] in
            await self?.fetchReply(thread: thread, message: id, key: key, own: own)
        }
    }

    /// PW.everyone: a plan was confirmed. Every reply that was refused for want of one is asked for again; the
    /// thinking dots stand where the quiet line was.
    func askAgainAfterPlan() {
        guard !stopped else { return }
        for (key, reply) in replies where reply == .needsPlan {
            replies[key] = nil
            ask(key)
        }
    }

    private func stopAsking(_ key: String) {
        asking.removeValue(forKey: key)?.cancel()
    }

    private func fetchReply(thread: String, message: UUID, key: String, own: Bool) async {
        defer {
            if !Task.isCancelled {
                asking[key] = nil
            }
        }
        var asks = 0
        var waited: Duration = .zero
        while !Task.isCancelled, !stopped {
            asks += 1
            do {
                let answer = try await client.send(Backend.Endpoints.ThreadReply(threadID: thread, messageID: message))
                guard !Task.isCancelled, !stopped else { return }
                note(answer.reply, for: key)
                return
            } catch let failure as Backend.Failure {
                guard !Task.isCancelled, !stopped else { return }
                // A19: the door's own `retryAfterSeconds` paces the asking, inside the budget
                guard Self.stillWriting(failure),
                      let wait = Flows.ReplyPacing.wait(after: failure, asked: asks, waited: waited, budget: Self.replyBudget)
                else {
                    // refused (the spend limit, a deleted message, no plan) or gave up
                    gaveUp(key, after: failure, own: own)
                    return
                }
                waited += wait
                guard await (try? clock.sleep(for: wait)) != nil else { return }
            } catch {
                return
            }
        }
    }

    /// The asking ended without a reply. For want of a plan (PW.everyone; never asked again by itself): the quiet
    /// line stands where the reply would be, and only the person's own send raises the plans. Anything else: the
    /// fixed line, as before threads.
    private func gaveUp(_ key: String, after failure: Backend.Failure, own: Bool) {
        if failure.kind == .subscriptionRequired {
            replies[key] = .needsPlan
            if own {
                planGate?.raise(.reply)
            }
        } else if replies[key] == .thinking {
            replies[key] = nil
        }
    }

    /// Retro's stored reply to one message, and what it rests on.
    private func note(_ answer: Backend.Threads.Message?, for key: String) {
        replies[key] = Self.reply(from: answer)
        cites[key] = Set((answer?.used ?? []).filter { $0.kind == .entry }.map { $0.id.lowercased() })
    }

    /// Retro may still be writing (the door's `upstream_timeout`), or the line dropped: ask again later. A19: the
    /// server's own `internal` is a fault, not a reply on its way; asking 16 more times never mends it.
    static func stillWriting(_ failure: Backend.Failure) -> Bool {
        switch failure.kind {
        case .upstreamTimeout, .upstreamUnavailable, .timedOut, .transport, .offline, .rateLimited: true
        default: false
        }
    }

    /// A stored reply as the page shows it: no reply, or no words, is silence.
    static func reply(from message: Backend.Threads.Message?) -> Reply {
        guard let words = message?.text.trimmingCharacters(in: .whitespacesAndNewlines), !words.isEmpty else { return .silent }
        return .said(words)
    }
}

extension Flows {
    /// 24b: Retro's words from the threads (`LiveThreads`), behind change 5's seam. A message the threads don't know
    /// (no threads yet, an old entry, still on the phone) keeps today's source: the fixed line or the old reply.
    @MainActor
    struct ServerThreadSource: JournalThreadSource {
        let threads: LiveThreads
        let fallback: any JournalThreadSource

        func retroWords(for entry: Journal.Entry) -> String? {
            guard entry.delivery == .sent else { return nil }
            switch threads.reply(for: entry) {
            case let .said(words)?: return words
            case .silent?: return ""
            case .thinking?, .needsPlan?: return nil
            case nil: return fallback.retroWords(for: entry)
            }
        }

        func needsPlan(for entry: Journal.Entry) -> Bool {
            guard entry.delivery == .sent else { return false }
            return threads.reply(for: entry) == .needsPlan || fallback.needsPlan(for: entry)
        }

        func retroThinking(for entry: Journal.Entry) -> Bool {
            entry.delivery == .sent && threads.reply(for: entry) == .thinking
        }
    }

    /// 24b: where the server says a new topic began (a thread that started after a long gap or a change of topic).
    /// The 3 h stopgap stays only as the offline fallback: for everything when the server has no threads (or hasn't
    /// answered yet), and for a message the server hasn't placed yet (still on the phone).
    @MainActor
    struct ServerTopicBreaks: TopicBreakSource {
        let threads: LiveThreads

        func opensTopic(_ entries: [Journal.Entry]) -> Set<String> {
            guard threads.available == true else { return GapTopicBreaks().opensTopic(entries) }
            let ordered = entries.sorted { $0.createdAt < $1.createdAt }
            var opens: Set<String> = []
            for (earlier, later) in zip(ordered, ordered.dropFirst()) {
                if threads.isPlaced(later) {
                    if threads.opensTopic(later) {
                        opens.insert(later.id)
                    }
                } else if later.createdAt.timeIntervalSince(earlier.createdAt) > GapTopicBreaks.gap {
                    opens.insert(later.id)
                }
            }
            return opens
        }
    }
}
