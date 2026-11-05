//
//  HealthConnector.swift
//  CN.health: the app's connect seam for Health. Ask iOS, tell the server (`source.connected`), then send completed
//  days in batches through the outbox: the last 14 on connect, later the days after the stored cursor (on stack
//  open and every foreground, at most every 6 hours). Completed days only: never today, never a day twice, and
//  a day that failed to read stays pending (and holds back the days after it, so none goes out twice).
//  Health numbers and text never reach a log, an error or an analytics event; logs are counts and codes.
//
import Foundation

actor HealthConnector: OnDeviceConnector {
    nonisolated let sourceID = "healthkit"

    /// Days of history sent on connect (the hard cap is `maxDays`).
    static let backfillDays = 14
    static let maxDays = 30
    /// Between two looks for new days.
    static let syncInterval: TimeInterval = 6 * 60 * 60

    private let source: any HealthSource
    private let outbox: Store.Outbox
    private let now: @Sendable () -> Date
    private let calendar: Calendar
    private var stopped = false
    private var lastCheckedAt: Date?
    private var checking = false

    init(source: any HealthSource, outbox: Store.Outbox, calendar: Calendar = .current, now: @escaping @Sendable () -> Date = { Date() }) {
        self.source = source
        self.outbox = outbox
        self.calendar = calendar
        self.now = now
    }

    /// The person signed out: nothing more is queued and a late Health answer is dropped.
    func stop() {
        stopped = true
    }

    // MARK: Connecting

    func connect() async -> OnDeviceResult {
        guard !stopped else { return .failed }
        guard source.isAvailable() else { return .unavailable }
        guard await source.requestAccess() else { return .denied }
        guard !stopped else { return .failed }
        let days = completedDays(count: Self.backfillDays)
        do {
            let reconnecting = try await outbox.sourceCursor(sourceID)?.initialDone == true
            try await outbox.enqueueConnected(sourceID: sourceID, startingAfter: days.first.map { dayKey($0, offset: -1) })
            // A person who connects again does not get their first 14 days sent a second time.
            if !reconnecting {
                try await queueBackfill(days: days)
            }
        } catch {
            return .failed
        }
        lastCheckedAt = now()
        return stopped ? .failed : .connected
    }

    /// Queues the last `count` completed days (never more than 30) as `initial_backfill` batches. A day with no snapshot
    /// holds the remaining days; no items at all queues nothing.
    func backfill(days count: Int) async throws {
        try await queueBackfill(days: completedDays(count: count))
    }

    private func queueBackfill(days: [Date]) async throws {
        let items = await source.items(for: days)
        let byDay = Dictionary(items.map { ($0.day, $0) }) { first, _ in first }
        var run: [HealthItem] = []
        for day in days {
            guard let item = byDay[dayKey(day)] else { break }
            run.append(item)
        }
        guard !stopped, !run.isEmpty else { return }
        try await outbox.enqueueBatches(sourceID: sourceID, runType: .initialBackfill, items: run, cursorBefore: nil)
    }

    // MARK: Later days

    /// Sends the completed days after the stored cursor if the last look was 6 hours ago or more, and Health access
    /// is still allowed. Returns how many days were queued (a count, nothing else).
    @discardableResult
    func syncIfDue() async -> Int {
        guard !stopped, !checking, source.isAvailable() else { return 0 }
        checking = true
        defer { checking = false }
        guard let cursor = try? await outbox.sourceCursor(sourceID) else { return 0 }
        let checked = lastCheckedAt ?? cursor.updatedAt
        guard now().timeIntervalSince(checked) >= Self.syncInterval, await source.hasAccess(), !stopped else { return 0 }
        lastCheckedAt = now()
        try? await outbox.touchSourceCursor(sourceID)
        let days = pendingDays(after: cursor.lastDay)
        guard !days.isEmpty else { return 0 }
        let items = await source.items(for: days)
        guard !stopped else { return 0 }
        // Only the unbroken run from the first pending day goes out: a day that failed to read holds back the later ones.
        let byDay = Dictionary(items.map { ($0.day, $0) }) { first, _ in first }
        var run: [HealthItem] = []
        for day in days {
            guard let item = byDay[dayKey(day)] else { break }
            run.append(item)
        }
        guard !run.isEmpty else { return 0 }
        let runType: Backend.Endpoints.SendSourceBatch.RunType = cursor.initialDone ? .incrementalSync : .initialBackfill
        do {
            let keys = try await outbox.enqueueBatches(sourceID: sourceID, runType: runType, items: run, cursorBefore: cursor.lastDay)
            guard !keys.isEmpty else { return 0 }
        } catch {
            return 0
        }
        return run.count
    }

    // MARK: Days

    /// The last `count` completed days (yesterday and back, 1...30), oldest first, as start-of-day dates.
    private func completedDays(count: Int) -> [Date] {
        let today = calendar.startOfDay(for: now())
        let n = min(max(count, 1), Self.maxDays)
        return (1 ... n).reversed().compactMap { calendar.date(byAdding: .day, value: -$0, to: today) }
    }

    /// The completed days after `lastDay`, oldest first, never today and never older than 30 days back.
    private func pendingDays(after lastDay: String) -> [Date] {
        let window = completedDays(count: Self.maxDays)
        return window.filter { dayKey($0) > lastDay }
    }

    private func dayKey(_ date: Date, offset: Int = 0) -> String {
        let shifted = calendar.date(byAdding: .day, value: offset, to: date) ?? date
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: shifted)
    }
}
