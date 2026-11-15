//
//  LiveJournalData+Drawer.swift
//  PL3.1d: the drawer's reads (contracts/PL3.1.md §1): every entry the person sent, newest first,
//  a page at a time, searchable, and one entry opened. The phone's own unsent entries come first
//  on the first page and match a search too; the server's list follows, de-duplicated; offline the
//  drawer still shows the phone's entries and today's, never an error. Deleting is live (JR.edit-delete.a,
//  in `LiveJournalData.delete`); editing still fails at once and the page hides the control until
//  JR.edit-delete.b. After `stop()`
//  both reads answer `signedOut`, even a list already on its way. `LiveEntriesData` (at the bottom)
//  is the `EntriesData` face the drawer and the entry page read over this data (JR.live.drawer).
//
import Foundation

extension LiveJournalData {
    /// The longest search the door takes (UTF-16 units); longer is clipped on the phone.
    static let longestSearch = 100

    /// Runs a drawer read as a task `stop()` can cancel (and that follows the caller's own cancellation), so a
    /// request waiting out its backoff is cancelled and never sent. Started after `stop()`, it answers at once; one
    /// that answers before `stop()` but resumes after it answers `signedOut` too.
    private func tracked<T: Sendable>(_ signedOut: T, _ work: @escaping @MainActor () async -> T) async -> T {
        guard !stopped else { return signedOut }
        let id = UUID()
        let task = Task {
            let answer = await work()
            readAnswered?()
            return answer
        }
        reads[id] = { task.cancel() }
        let result = await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
        reads[id] = nil
        // a read that answered just before `stop()` keeps its answer (cancelling a finished task changes nothing):
        // checked here, after the caller resumes, so the next person's drawer never gets it
        return stopped ? signedOut : result
    }

    func entries(cursor: String?, query: String?) async -> Result<Flows.Page<Journal.Entry>, Flows.Failure> {
        await tracked(.failure(.signedOut)) { await self.readEntries(cursor: cursor, query: query) }
    }

    private func readEntries(cursor: String?, query: String?) async -> Result<Flows.Page<Journal.Entry>, Flows.Failure> {
        // After sign-out nothing is read: the store is closing, and the next person's drawer must never get this answer.
        guard !stopped else { return .failure(.signedOut) }
        let search = Self.cleaned(query)
        let phone = cursor == nil ? await phoneEntries(matching: search) : []
        // the person signed out while the store was read: no request goes out for them
        guard !stopped else { return .failure(.signedOut) }
        do {
            let listed = try await repository.listEntries(cursor: cursor, search: search)
            // the person signed out while the list was on its way: it lands nowhere
            guard !stopped else { return .failure(.signedOut) }
            let server = withoutDeleted(listed.entries).map { entry in
                entry.replacingMatches(entry.matches?.filter { Self.valid($0, in: entry.text) })
            }
            return .success(Flows.Page(items: Self.deduplicated(phone + server), nextCursor: listed.nextCursor))
        } catch let failure as Backend.Failure {
            // a list that fails while the session is torn down is a sign-out, not an offline page of the old person's rows
            guard !stopped else { return .failure(.signedOut) }
            guard cursor == nil, failure.flowFailure.kind == .network else { return .failure(failure.flowFailure) }
            let today = await repository.cachedToday(day: repository.localDay()) ?? []
            guard !stopped else { return .failure(.signedOut) }
            let kept = withoutDeleted(today).reversed().compactMap { Self.matching($0, search) }
            return .success(Flows.Page(items: Self.deduplicated(phone + kept), nextCursor: nil))
        } catch {
            return .failure(stopped ? .signedOut : Flows.Failure(.unknown))
        }
    }

    func entry(id: String) async -> Result<Journal.Entry, Flows.Failure> {
        await tracked(.failure(.signedOut)) { await self.readEntry(id: id) }
    }

    private func readEntry(id: String) async -> Result<Journal.Entry, Flows.Failure> {
        let row = await repository.row(id: id)
        guard !stopped else { return .failure(.signedOut) }
        if let row, row.syncState != .sent {
            return .success(Self.entry(from: row))
        }
        let today = await repository.cachedToday(day: repository.localDay())
        guard !stopped else { return .failure(.signedOut) }
        let known = today?.first { $0.id == id || $0.serverId == id }
        if let known, known.reading == .read {
            return .success(known)
        }
        do {
            return try await .success(repository.fetchEntry(id: row?.serverID ?? known?.serverId ?? id))
        } catch let failure as Backend.Failure {
            if let kept = known ?? row.map({ Self.entry(from: $0) }) {
                return .success(kept)
            }
            return .failure(failure.flowFailure)
        } catch {
            return .failure(stopped ? .signedOut : Flows.Failure(.unknown))
        }
    }

    // MARK: Pieces

    /// The search as the door takes it: trimmed, clipped, or nil when empty.
    static func cleaned(_ query: String?) -> String? {
        guard let trimmed = query?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        let units = Array(trimmed.utf16.prefix(longestSearch))
        return String(decoding: units, as: UTF16.self)
    }

    private func phoneEntries(matching search: String?) async -> [Journal.Entry] {
        await repository.phoneOnlyRows().compactMap { row in
            guard let search else { return Self.entry(from: row) }
            let spans = Self.spans(of: search, in: row.text)
            return spans.isEmpty ? nil : Self.entry(from: row, matches: spans)
        }
    }

    /// The entry with its matched spans, or nil when the search isn't in it. With no search, the entry as it is.
    static func matching(_ entry: Journal.Entry, _ search: String?) -> Journal.Entry? {
        guard let search else { return entry }
        let spans = spans(of: search, in: entry.text)
        return spans.isEmpty ? nil : entry.replacingMatches(spans)
    }

    /// Every occurrence of `search` in `text`, ignoring case, in UTF-16 units.
    static func spans(of search: String, in text: String) -> [Journal.Entry.Match] {
        let whole = text as NSString
        var matches: [Journal.Entry.Match] = []
        var from = NSRange(location: 0, length: whole.length)
        while from.length > 0 {
            let found = whole.range(of: search, options: .caseInsensitive, range: from)
            guard found.location != NSNotFound, found.length > 0 else { break }
            matches.append(Journal.Entry.Match(start: found.location, length: found.length))
            let next = found.location + found.length
            from = NSRange(location: next, length: whole.length - next)
        }
        return matches
    }

    /// A range that sits inside the text it matches.
    static func valid(_ match: Journal.Entry.Match, in text: String) -> Bool {
        match.start >= 0 && match.length > 0 && match.start + match.length <= text.utf16.count
    }

    /// One entry each: by the id the app sent it under, then by the server's.
    static func deduplicated(_ entries: [Journal.Entry]) -> [Journal.Entry] {
        var seen: Set<String> = []
        return entries.filter { entry in
            let keys = [entry.clientEntryId, entry.serverId].compactMap(\.self)
            guard !keys.contains(where: seen.contains) else { return false }
            seen.formUnion(keys)
            return true
        }
    }
}

extension Flows.Journal.Entry {
    /// The same entry with other matches. The entry keeps its delivery.
    func replacingMatches(_ matches: [Match]?) -> Self {
        guard self.matches != matches, let data = try? Backend.Coding.encoder.encode(self),
              var object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        else { return self }
        object["matches"] = matches?.map { ["start": $0.start, "length": $0.length] }
        guard let changed = try? JSONSerialization.data(withJSONObject: object),
              var copy = try? Backend.Coding.decoder.decode(Self.self, from: changed)
        else { return self }
        copy.delivery = delivery
        return copy
    }
}

/// The drawer's and the entry page's seam over the live journal, one per person (built over the person's
/// `LiveJournalData`, which `PersonStack` already holds). A thin face rather than a conformance of
/// `LiveJournalData` itself: `Flows.JournalData.today` (today's thread) and `EntriesData.today` (the local
/// day) share a name, as do its `timeZone` closure and the protocol's zone, so one class cannot be both.
/// Observable, so the drawer redraws when the journal's connection changes.
@MainActor
@Observable
final class LiveEntriesData: EntriesData {
    @ObservationIgnored private let journal: LiveJournalData

    init(_ journal: LiveJournalData) {
        self.journal = journal
    }

    func entries(cursor: String?, query: String?) async -> Result<Flows.Page<Flows.Journal.Entry>, Flows.Failure> {
        await journal.entries(cursor: cursor, query: query)
    }

    func entry(id: String) async -> Result<Flows.Journal.Entry, Flows.Failure> {
        await journal.entry(id: id)
    }

    func retry(clientEntryId: String) async {
        await journal.retry(clientEntryId: clientEntryId)
    }

    func delete(id: String) async -> Flows.Journal.WriteOutcome {
        await journal.delete(id: id)
    }

    var isOffline: Bool {
        !journal.isOnline
    }

    var today: String {
        Store.Outbox.day(of: journal.now(), in: journal.timeZone())
    }

    var timeZone: TimeZone {
        journal.timeZone()
    }
}
