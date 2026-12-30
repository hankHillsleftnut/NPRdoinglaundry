//
//  LiveJournalData.swift
//  PL3.1a: the journal's live data (contracts/PL3.1.md): today and sending. Built per signed-in
//  user by `AppEnvironment`, it never touches GRDB or the client itself: reads go through
//  `Repositories.Journal`, writes through the outbox. Today is shown from the store at once
//  (the rows written here, plus the last list the server gave) and refreshed from the server;
//  delivery comes only from watching the rows, so a bubble's state is whatever the drainer
//  wrote, never the seam's guess. The brief (PL3.1b) is worked out from the last answer at the
//  person's day, and looked for again while it's being made. Guesses (PL3.1c) show from the last
//  list with answers waiting to be sent applied. The drawer (PL3.1d, in the Drawer extension) reads
//  the server and the phone. "What Retro took" and corrections are PL3.1e; until then they answer
//  with a failure and never throw. When the app comes back on the same day (P09.live) the root calls
//  `refresh()`: the same load, at most once a minute, never alongside another, and never after `stop()`.
//
import Foundation
import Observation

@MainActor
@Observable
final class LiveJournalData: Flows.JournalData {
    typealias Journal = Flows.Journal

    /// An entry longer than this (UTF-16 units) is refused on the phone; the door's limit.
    static let longestEntry = 20000

    private(set) var today: Flows.Loadable<[Journal.Entry]> = .loading
    private(set) var brief: Flows.Loadable<Journal.BriefSlot> = .loading
    private(set) var guesses: [Journal.Guess] = []
    private(set) var isOnline = true

    @ObservationIgnored let repository: Platform.Repositories.Journal
    @ObservationIgnored private let outbox: Store.Outbox
    @ObservationIgnored private let reachability: any Backend.Reachability
    @ObservationIgnored let now: @Sendable () -> Date
    @ObservationIgnored let timeZone: @Sendable () -> TimeZone
    @ObservationIgnored private let clock: any Clock<Duration>
    @ObservationIgnored private var latest: Backend.Endpoints.BriefLatest.Latest?
    @ObservationIgnored private var briefPoll: Task<Void, Never>?
    /// The guesses as the server last gave them, before the person's own taps and queued answers.
    @ObservationIgnored private var offered: [Journal.Guess]?
    @ObservationIgnored var server: [Journal.Entry]?
    @ObservationIgnored var rows: [Store.EntryRow] = []
    @ObservationIgnored private var acknowledgements: [String: String] = [:]
    /// Where Retro's reply is asked for; nil sends no reply (the fixed line stays).
    @ObservationIgnored private let conversation: (any Backend.Sending)?
    /// 24b: Retro's replies and the topic breaks from the server's threads; nil keeps the journal as before threads.
    @ObservationIgnored let threads: LiveThreads?
    /// Typed entries saved here this session that Retro has not been asked about yet.
    @ObservationIgnored private var awaitingReply: Set<String> = []
    /// Retro's replies by entry, kept in memory ("" is a silent reply). Observed: the thread redraws when one lands.
    private var replies: [String: String] = [:]
    /// PW.everyone (`LiveJournalData+Plan`): the entries whose reply the old door refused for want of a plan
    /// (observed: the quiet line shows), and where "show the plans" is said.
    var planNeeded: Set<String> = []
    @ObservationIgnored var planGate: Flows.PlanGate?

    /// The entries each of those replies rests on, so a delete can silence a reply that cited one at once (review M2).
    @ObservationIgnored private var replyCites: [String: Set<String>] = [:]
    /// Retro's reply asks under way, by entry: a deleted entry's ask is cancelled, so its words are never sent again.
    @ObservationIgnored private var replyTasks: [String: Task<Void, Never>] = [:]
    /// 24b: the look at the threads under way (A21: one at a time; a new look ends the one before; cancelled on stop).
    @ObservationIgnored private var threadLook: Task<Void, Never>?
    /// How many times a reply that timed out is asked for again, and the wait between when the door gave none (A19).
    static let replyRetries = 15 // B113: 15 waits of 20 s cover a reply that takes up to 300 s
    static let replyRetryWait: Duration = .seconds(20)
    /// All the waiting one reply gets in one run: 300 s. The door's `retryAfterSeconds` paces the asks inside it.
    static let replyBudget: Duration = replyRetryWait * replyRetries
    @ObservationIgnored private var observing: Task<Void, Never>?
    @ObservationIgnored private var watchingReachability: Task<Void, Never>?
    @ObservationIgnored private var day: String?
    /// Loads (or refreshes) under way; a refresh never starts beside one.
    @ObservationIgnored private var loadsRunning = 0
    /// When the last load started; nil until the page has loaded once.
    @ObservationIgnored private var lastLoad: Date?
    /// After `stop()` nothing more is fetched or written: the next person's page never gets a late answer.
    @ObservationIgnored private(set) var stopped = false
    /// The drawer's reads under way (list, one entry), so `stop()` can cancel them: the client's retry then
    /// sends nothing more. Keyed so a finished read removes only itself.
    @ObservationIgnored var reads: [UUID: () -> Void] = [:]
    /// Tests only: runs on a drawer read's own task as soon as the read has answered, before its caller resumes.
    @ObservationIgnored var readAnswered: (@MainActor () -> Void)?
    /// The look at today after a delete (tests wait for it).
    @ObservationIgnored var afterDelete: Task<Void, Never>?
    /// Ids (server and client) of entries deleted from this phone: a list that resumes here after the delete, though
    /// fetched before it, never puts one back on the page.
    @ObservationIgnored var deletedIDs: Set<String> = []
    /// Entries a delete has looked up on the server (by the id it was asked under): a retry after a lost answer reuses the
    /// verified identity, so the server's `not_found` then reads as gone instead of as an unknown id.
    @ObservationIgnored var verifiedDeleteTargets: [String: DeleteTarget] = [:]

    init(
        repository: Platform.Repositories.Journal,
        outbox: Store.Outbox,
        reachability: any Backend.Reachability,
        now: @escaping @Sendable () -> Date = { Date() },
        timeZone: @escaping @Sendable () -> TimeZone = { .current },
        clock: any Clock<Duration> = ContinuousClock(),
        conversation: (any Backend.Sending)? = nil,
        threads: LiveThreads? = nil
    ) {
        self.conversation = conversation
        self.threads = threads
        self.clock = clock
        self.repository = repository
        self.outbox = outbox
        self.reachability = reachability
        self.now = now
        self.timeZone = timeZone
    }

    /// Stops watching the rows and the connection. Called before the person's store is erased.
    func stop() {
        stopped = true
        afterDelete?.cancel()
        reads.values.forEach { $0() }
        reads = [:]
        observing?.cancel()
        watchingReachability?.cancel()
        replyTasks.values.forEach { $0.cancel() }
        replyTasks = [:]
        threadLook?.cancel()
        threadLook = nil
        threads?.stop()
        briefPoll?.cancel()
        briefPoll = nil
        observing = nil
        watchingReachability = nil
    }

    // MARK: Today

    func load() async {
        guard !stopped else { return }
        loadsRunning += 1
        defer { loadsRunning -= 1 }
        lastLoad = now()
        startWatchingReachability()
        let loadDay = await repository.localDay()
        guard !stopped else { return }
        await startObserving(day: loadDay)
        // A6: today, the brief and the guesses are asked for side by side; each used to wait for the one before
        // (the guesses are a slow agent call), which put every round trip end to end before the brief card showed.
        // Each still writes only what is current for `loadDay`.
        async let todayLoaded = loadToday(day: loadDay)
        async let briefLoaded: Void = loadBrief(day: loadDay)
        async let guessesLoaded: Void = loadGuesses(day: loadDay)
        if await todayLoaded {
            lookAtThreads()
        }
        _ = await (briefLoaded, guessesLoaded)
    }

    /// Today from the cache, then the server. False when the load should go no further (cancelled, stopped,
    /// or the day moved on while it waited).
    private func loadToday(day loadDay: String) async -> Bool {
        // PR #420 L4: the three loads start side by side a moment after `load()` checked; a stop in between asks nothing
        guard isCurrent(loadDay) else { return false }
        if server == nil, let cached = await repository.cachedToday(day: loadDay), isCurrent(loadDay) {
            server = cached
            publish()
        }
        do {
            let fresh = try await repository.refreshToday(day: loadDay)
            guard isCurrent(loadDay) else { return false }
            server = fresh
            publish()
        } catch is CancellationError {
            return false
        } catch {
            guard isCurrent(loadDay) else { return false }
            let failure = (error as? Backend.Failure)?.flowFailure ?? Flows.Failure(.unknown)
            // Cached or phone-only entries are still true; only an empty page shows the failure.
            if server == nil, rows.isEmpty {
                today = .failed(failure)
            } else {
                publish()
            }
        }
        return true
    }

    /// An answer asked for on `loadDay` may still be written: not stopped, and still the same day.
    func isCurrent(_ loadDay: String) -> Bool {
        !stopped && day == loadDay
    }

    // MARK: Coming back (P09.live)

    /// The shortest time, in seconds, between two looks at the server when the app comes back.
    static let refreshInterval: TimeInterval = 60

    /// The app came back on the same day: today, the brief and the guesses are fetched again, and what is shown
    /// stays until a new answer replaces it (no skeleton, no error over a loaded page). Nothing happens before the
    /// first load, within a minute of the last one, while one is running, offline, or after `stop()`.
    func refresh() async {
        guard !stopped, loadsRunning == 0, isOnline, let lastLoad else { return }
        let since = now().timeIntervalSince(lastLoad)
        // a clock set back counts as time passed, so the page is never stuck waiting for it to catch up
        guard since < 0 || since >= Self.refreshInterval else { return }
        await load()
    }

    // MARK: Guesses (PL3.1c)

    private func loadGuesses(day loadDay: String) async {
        // PR #420 L4: beside today's load (A6) this no longer waits for it, so it asks nothing once stopped or the day moved on
        guard isCurrent(loadDay), !Task.isCancelled else { return }
        if offered == nil, let cached = await repository.cachedGuesses(), isCurrent(loadDay) {
            offered = cached
            await publishGuesses(day: loadDay)
        }
        do {
            let fresh = try await repository.refreshGuesses()
            guard isCurrent(loadDay) else { return }
            offered = fresh
            await publishGuesses(day: loadDay)
        } catch is CancellationError {
            return
        } catch {
            // A failed look keeps what was kept; guesses have no failed state, they just aren't there.
            await publishGuesses(day: loadDay)
        }
    }

    /// The guesses with answers still waiting to be sent applied: a queued answer's status wins over the server's.
    private func publishGuesses(day loadDay: String) async {
        let queued = await repository.queuedAnswers()
        guard isCurrent(loadDay) else { return }
        guesses = (offered ?? []).map { guess in
            queued[guess.id].map { Self.answered(guess, $0 == .yes ? .confirmed : .declined) } ?? guess
        }
    }

    private static func answered(_ guess: Journal.Guess, _ status: Journal.Guess.Status) -> Journal.Guess {
        Journal.Guess(
            id: guess.id, question: guess.question, framework: guess.framework, rationale: guess.rationale,
            status: status, restsOn: guess.restsOn
        )
    }

    private func setStatus(_ id: String, _ status: Journal.Guess.Status) {
        guesses = guesses.map { $0.id == id ? Self.answered($0, status) : $0 }
        offered = offered?.map { $0.id == id ? Self.answered($0, status) : $0 }
    }

    /// The answer takes at once on screen and goes into the outbox (PL3.1c): one row whose id is the
    /// idempotency key, so every attempt, whenever the phone gets to it, carries the same key and the server
    /// keeps the first answer. A refusal comes back later as a dead row: the guess is offered again.
    func answer(_ guess: Journal.Guess, verdict: Journal.GuessVerdict) async -> Journal.GuessOutcome {
        let before = guess.status
        setStatus(guess.id, verdict == .yes ? .confirmed : .declined)
        do {
            _ = try await outbox.enqueueGuessAnswer(guessID: guess.id, verdict: verdict)
            return .queued
        } catch {
            setStatus(guess.id, before)
            return .failed(Flows.Failure(.unknown))
        }
    }

    // MARK: The brief (PL3.1b)

    /// One brief by id, any day's (JR-2 opened from the podcasts lead). Nothing is fetched after `stop()`.
    func brief(id: String) async throws -> Journal.Brief {
        guard !stopped else { throw CancellationError() }
        let brief = try await repository.brief(id: id)
        guard !stopped else { throw CancellationError() }
        return brief
    }

    /// When to look again while a brief is being made: at the time it is due, then 2, 5, 10 and 15 minutes
    /// after. Then it stops until the next load (the app coming to the front), which starts the same looks
    /// again from then if the brief is still being made.
    static let pollOffsets: [Duration] = [.zero, .seconds(120), .seconds(300), .seconds(600), .seconds(900)]

    private func loadBrief(day: String) async {
        // PR #420 L4: as the guesses: nothing is asked once stopped or the day moved on
        guard isCurrent(day), !Task.isCancelled else { return }
        if latest == nil, let cached = await repository.cachedBrief(), isCurrent(day) {
            latest = cached
            publishBrief(day: day)
        }
        do {
            let fresh = try await repository.refreshBrief()
            guard isCurrent(day) else { return }
            latest = fresh
            publishBrief(day: day)
        } catch is CancellationError {
            return
        } catch {
            guard isCurrent(day) else { return }
            // A kept brief is still true; with nothing kept the card says it couldn't load.
            if latest == nil {
                brief = .failed((error as? Backend.Failure)?.flowFailure ?? Flows.Failure(.unknown))
            } else {
                publishBrief(day: day)
            }
        }
    }

    /// The card's slot from what is known, at the person's day now; starts or ends the wait for a brief being made.
    private func publishBrief(day: String) {
        guard let latest else { return }
        let slot = Journal.BriefSlot.derive(from: latest, today: day)
        brief = .loaded(slot)
        if case let .making(readyBy?) = slot {
            watchForBrief(readyBy: readyBy, day: day)
        } else {
            briefPoll?.cancel()
            briefPoll = nil
        }
    }

    private func watchForBrief(readyBy: Date, day: String) {
        guard briefPoll == nil else { return }
        // Past the whole wait (the app came back late), the same looks start again from now.
        let lastLook = readyBy.addingTimeInterval(Self.pollOffsets.last?.seconds ?? 0)
        let start = lastLook < now() ? now() : readyBy
        briefPoll = Task { [weak self] in
            for offset in Self.pollOffsets {
                guard let self, !Task.isCancelled else { return }
                let wait = start.addingTimeInterval(offset.seconds).timeIntervalSince(now())
                guard wait > 0 else { continue }
                do {
                    try await clock.sleep(for: .seconds(wait))
                } catch {
                    return
                }
                if await refreshWhileMaking(day: day) {
                    break
                }
            }
            // A cancelled wait was ended by whoever cancelled it, and may already have been replaced.
            if let self, !Task.isCancelled {
                briefPoll = nil
            }
        }
    }

    /// One look while waiting; true when the wait is over (the brief came, or the server asks us to stop).
    private func refreshWhileMaking(day: String) async -> Bool {
        let fresh: Backend.Endpoints.BriefLatest.Latest
        do {
            fresh = try await repository.refreshBrief()
        } catch let failure as Backend.Failure {
            if case .rateLimited = failure.kind {
                return true
            }
            return false
        } catch {
            return true
        }
        guard isCurrent(day) else { return true }
        latest = fresh
        publishBrief(day: day)
        if case .making = brief.value {
            return false
        }
        return true
    }

    private func startObserving(day newDay: String) async {
        guard day != newDay || observing == nil else { return }
        observing?.cancel()
        // A wait for the brief belongs to its day; the new day's load starts its own.
        briefPoll?.cancel()
        briefPoll = nil
        day = newDay
        server = nil
        rows = []
        let stream = repository.rows(day: newDay)
        observing = Task { [weak self] in
            for await changed in stream {
                guard !Task.isCancelled, let self else { return }
                // a snapshot read before a delete's write can still arrive after it: a deleted entry stays off the page
                rows = withoutDeleted(rows: changed)
                publish()
            }
        }
    }

    private func startWatchingReachability() {
        guard watchingReachability == nil else { return }
        let stream = reachability.changes()
        watchingReachability = Task { [weak self] in
            for await online in stream {
                guard !Task.isCancelled, let self else { return }
                isOnline = online
            }
        }
    }

    /// Today from what is known now. Nothing is shown as loaded until the store or the server has said something.
    func publish() {
        for row in rows {
            if let line = row.acknowledgement {
                acknowledgements[row.localID] = line
            }
        }
        askForReplies()
        if server == nil, rows.isEmpty, case .loading = today {
            return
        }
        today = .loaded(Self.merged(server: withoutDeleted(server ?? []), rows: rows))
    }

    /// `entries` less any this phone has deleted (by the server's id, the client's id or the page's id).
    func withoutDeleted(_ entries: [Journal.Entry]) -> [Journal.Entry] {
        deletedIDs.isEmpty ? entries : entries.filter { entry in
            !deletedIDs.contains(entry.id) && !(entry.serverId.map(deletedIDs.contains) ?? false)
                && !(entry.clientEntryId.map(deletedIDs.contains) ?? false)
        }
    }

    /// `rows` less any this phone has deleted (by the server's id or the client's id).
    func withoutDeleted(rows: [Store.EntryRow]) -> [Store.EntryRow] {
        deletedIDs.isEmpty ? rows : rows.filter { row in
            !deletedIDs.contains(row.localID) && !(row.serverID.map(deletedIDs.contains) ?? false)
        }
    }

    // MARK: Sending

    @discardableResult
    func send(text: String) async -> Journal.WriteOutcome {
        await enqueue(kind: .typed, text: text, mediaPath: nil)
    }

    func sendVoice(_ note: Journal.VoiceNote) async {
        _ = await enqueue(kind: .voice, text: note.transcript, mediaPath: note.recordingPath)
    }

    /// Saves the entry; `.failed` when nothing was saved, so the screen can hand the words back.
    private func enqueue(kind: Backend.Endpoints.CreateEntry.Kind, text: String, mediaPath: String?) async -> Journal.WriteOutcome {
        guard text.utf16.count <= Self.longestEntry,
              let draft = Store.EntryDraft(kind: kind, text: text, createdAt: now(), mediaPath: mediaPath)
        else { return .failed(Flows.Failure(.unknown)) }
        // The row lands in the store; the observation shows it as waiting. Nothing is appended here.
        do {
            let id = try await outbox.enqueueEntry(draft)
            if kind == .typed {
                awaitingReply.insert(id.uuidString.lowercased())
            }
            return .queued
        } catch {
            return .failed(Flows.Failure(.unknown))
        }
    }

    func retry(clientEntryId: String) async {
        guard !stopped, isOnline, let id = UUID(uuidString: clientEntryId) else { return }
        // today's thread first; a failed row from another day is only in the store (the drawer lists every day)
        var failed = false
        if case .failed? = today.value?.first(where: { $0.clientEntryId == clientEntryId })?.delivery {
            failed = true
        } else {
            failed = await repository.row(id: clientEntryId)?.syncState == .failed
        }
        guard failed, !stopped else { return }
        try? await outbox.retry(entityID: id)
        await outbox.drain(reason: .manual)
    }

    func acknowledgement(for clientEntryId: String) -> String? {
        acknowledgements[clientEntryId]
    }

    func reply(for clientEntryId: String) -> String? {
        replies[clientEntryId]
    }

    /// Asks Retro again about entries already sent (PW.everyone: after a plan is confirmed).
    func askAgain(about entries: Set<String>) {
        awaitingReply.formUnion(entries)
        askForReplies()
    }

    // MARK: Retro's reply (F32)

    /// Once an entry written here has reached the server, Retro is asked about it (a separate call; the entry
    /// itself is the outbox's). Any failure leaves the fixed line, and never touches the entry.
    private func askForReplies() {
        guard conversation != nil || threads != nil, !stopped, !awaitingReply.isEmpty else { return }
        for row in rows where row.syncState == .sent && awaitingReply.contains(row.localID) {
            awaitingReply.remove(row.localID)
            // 24b: a message that landed in a thread is answered there; one sent the old way keeps the old door. Each
            // message is asked one way only (review M1): the ledger refuses the old door for one the thread door asked.
            if threads?.adopt(row.localID) == true {
                continue
            }
            guard conversation != nil, threads?.ledger.claimAsk(row.localID, via: .oldDoor) ?? true,
                  let id = UUID(uuidString: row.localID),
                  // the entry's server id goes with it, so deleting the entry deletes the reply and what came of it (H1)
                  let request = Backend.Endpoints.Conversation(turnID: id, text: row.text, createdAt: row.createdAt, entryID: row.serverID)
            else { continue }
            replyTasks[row.localID] = Task { [weak self] in await self?.fetchReply(request, entry: row.localID) }
        }
    }

    /// A deleted entry's reply ask stops: a retry waiting out its pause never sends the entry's words again.
    func cancelReply(for entry: String) {
        replyTasks.removeValue(forKey: entry)?.cancel()
    }

    private func fetchReply(_ request: Backend.Endpoints.Conversation, entry: String) async {
        guard let conversation else { return }
        var asked = 0
        var waited: Duration = .zero
        while !Task.isCancelled, !stopped {
            asked += 1
            do {
                let answer = try await conversation.send(request)
                guard !stopped else { return }
                replies[entry] = answer.reply.text.trimmingCharacters(in: .whitespacesAndNewlines)
                replyCites[entry] = Set((answer.reply.used ?? []).filter { $0.kind == .entry }.map { $0.id.lowercased() })
                return
            } catch let failure as Backend.Failure {
                // PW.everyone: a reply that needs a plan is never asked for again by itself
                if failure.kind == .subscriptionRequired {
                    return replyNeedsPlan(entry)
                }
                // a timeout or a bad moment on the line: the same key again (the server answers once); anything else
                // (the spend limit, a refusal, no table yet) leaves the fixed line
                guard Self.retriesReply(failure) else { return }
                // F358: the fixed line is never the final answer: a reply that couldn't be fetched is asked again at the next look
                // A19: the door's own `retryAfterSeconds` paces the asking, inside the budget
                guard let wait = Flows.ReplyPacing.wait(after: failure, asked: asked, waited: waited, budget: Self.replyBudget)
                else { return awaitingReply.formUnion([entry]) }
                waited += wait
                guard await (try? clock.sleep(for: wait)) != nil else { return }
            } catch {
                return
            }
        }
    }

    static func retriesReply(_ failure: Backend.Failure) -> Bool {
        switch failure.kind {
        case .upstreamTimeout, .upstreamUnavailable, .timedOut, .transport, .offline: true
        default: false
        }
    }
}

extension LiveJournalData {
    /// After a delete (24b review M2): a reply that rested on the deleted entry says nothing from now on.
    func silenceReplies(citing ids: Set<String>) {
        for (entry, cites) in replyCites where !cites.isDisjoint(with: ids) {
            replies[entry] = ""
        }
    }

    /// 24b: looks at the threads for today's entries, beside the rest of the load (never holding it up).
    private func lookAtThreads() {
        guard let threads, !stopped else { return }
        let entries = today.value ?? []
        threadLook?.cancel()
        threadLook = Task { await threads.refresh(covering: entries) }
    }

    // MARK: Not yet (PL3.1e); `delete` is in LiveJournalData+Delete.

    func edit(id _: String, text _: String) async -> Journal.WriteOutcome {
        .failed(Flows.Failure(.unknown))
    }

    func tookUpdates(id _: String) -> AsyncStream<Result<Journal.Took, Flows.Failure>> {
        AsyncStream { continuation in
            continuation.yield(.failure(Flows.Failure(.unknown)))
            continuation.finish()
        }
    }

    func correct(text _: String, about _: Journal.ClaimRef?) async -> Journal.CorrectionOutcome {
        .failed(Flows.Failure(.unknown))
    }

    func confirm(_: Journal.ClaimRef, mode _: Journal.CorrectionMode, note _: String?) async -> Journal.CorrectionOutcome {
        .failed(Flows.Failure(.unknown))
    }
}

private extension Duration {
    var seconds: TimeInterval {
        TimeInterval(components.seconds) + TimeInterval(components.attoseconds) / 1e18
    }
}
