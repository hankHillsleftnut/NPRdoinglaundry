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

    /// While Retro is still writing (the door's `upstream_timeout`), how long to wait before asking again, and how
    /// many asks in all; past that the fixed line shows until the next look.
    /// B113: a slow reply can take up to 300 s, and the door answers `upstream_timeout` (retry after at most 20 s) until
    /// then: 17 asks, 20 s apart, wait 320 s in all, so the app keeps asking by itself until the reply lands.
    static let replyWait: Duration = .seconds(20)
    static let replyAsks = 17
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
        ask(key)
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
        guard !stopped else { return }
        available = true
        ledger.markAvailable()
        let earliest = entries.map(\.createdAt).min()
        var seen: Set<String> = []
        for summary in listed.threads where !summary.legacy {
            // newest activity first: once a thread ended before today's first entry, so did every one after it
            if let earliest, summary.lastActivityAt < earliest.addingTimeInterval(-Self.clockSlack) {
                break
            }
            guard let found = try? await client.send(Backend.Endpoints.ThreadByID(id: summary.id)) else { continue }
            guard !stopped else { return }
            seen.formUnion(read(found, asking: wanted))
            if wanted.isSubset(of: seen) {
                break
            }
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
    private func ask(_ key: String) {
        guard !stopped, asking[key] == nil, let thread = threadOf[key], let id = UUID(uuidString: key),
              ledger.claimAsk(key, via: .threadDoor)
        else { return }
        switch replies[key] {
        case .said?, .silent?: return
        case .thinking?, nil: replies[key] = .thinking
        }
        asking[key] = Task { [weak self] in
            await self?.fetchReply(thread: thread, message: id, key: key)
        }
    }

    private func stopAsking(_ key: String) {
        asking.removeValue(forKey: key)?.cancel()
    }

    private func fetchReply(thread: String, message: UUID, key: String) async {
        defer {
            if !Task.isCancelled {
                asking[key] = nil
            }
        }
        var asks = 0
        while !Task.isCancelled, !stopped {
            asks += 1
            do {
                let answer = try await client.send(Backend.Endpoints.ThreadReply(threadID: thread, messageID: message))
                guard !Task.isCancelled, !stopped else { return }
                note(answer.reply, for: key)
                return
            } catch let failure as Backend.Failure {
                guard !Task.isCancelled, !stopped else { return }
                guard Self.stillWriting(failure), asks < Self.replyAsks else {
                    // refused (the spend limit, a deleted message) or gave up: the fixed line, as before threads
                    if replies[key] == .thinking {
                        replies[key] = nil
                    }
                    return
                }
                guard await (try? clock.sleep(for: Self.replyWait)) != nil else { return }
            } catch {
                return
            }
        }
    }

    /// Retro's stored reply to one message, and what it rests on.
    private func note(_ answer: Backend.Threads.Message?, for key: String) {
        replies[key] = Self.reply(from: answer)
        cites[key] = Set((answer?.used ?? []).filter { $0.kind == .entry }.map { $0.id.lowercased() })
    }

    /// Retro may still be writing (the door's `upstream_timeout`), or the line dropped: ask again later.
    static func stillWriting(_ failure: Backend.Failure) -> Bool {
        switch failure.kind {
        case .upstreamTimeout, .upstreamUnavailable, .timedOut, .transport, .offline, .rateLimited, .internal: true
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
            case .thinking?: return nil
            case nil: return fallback.retroWords(for: entry)
            }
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
