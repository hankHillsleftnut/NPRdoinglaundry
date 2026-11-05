import Foundation
@testable import Retrospect

/// Health, scripted: which days have a snapshot, whether the device has Health, whether the sheet is allowed and
/// whether read access still reads as allowed. Remembers every day it was asked for. An item's canonical text is
/// a sentinel the privacy test looks for.
final class ScriptedHealth: HealthSource, @unchecked Sendable {
    static let sentinel = "SENTINEL-PRIVATE-NUMBERS-8123"

    private let lock = NSLock()
    private var snapshotDays: Set<String>?
    private var asked: [[String]] = []
    var available = true
    var grants = true
    var access = true
    /// A test holds `items(for:)` here until it opens the gate.
    var gate: Gate?
    var accessGate: Gate?

    /// `days`: only these have a snapshot; nil means every day asked for does.
    init(days: Set<String>? = nil) {
        snapshotDays = days
    }

    func setDays(_ days: Set<String>?) {
        lock.withLock { snapshotDays = days }
    }

    var requested: [[String]] {
        lock.withLock { asked }
    }

    func isAvailable() -> Bool { available }
    func requestAccess() async -> Bool { grants }
    func hasAccess() async -> Bool {
        if let accessGate {
            try? await accessGate.wait()
        }
        return access
    }

    func items(for days: [Date]) async -> [HealthItem] {
        let keys = days.map(Self.key)
        lock.withLock { asked.append(keys) }
        if let gate {
            try? await gate.wait()
        }
        let present = lock.withLock { snapshotDays }
        return keys.filter { present?.contains($0) ?? true }.map(Self.item)
    }

    static func item(_ day: String) -> HealthItem {
        HealthItem(
            day: day, occurredAt: "\(day)T00:00:00Z", timeZone: "UTC", canonicalText: "\(day): \(sentinel)",
            normalized: ["steps": 8200, "sleep_hours": 6.5, "metric_availability": ["steps": true]]
        )
    }

    static func key(_ date: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }
}
