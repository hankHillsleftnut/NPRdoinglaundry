//
//  HealthSource.swift
//  CN.health: what the connector needs from Health, behind a protocol so tests script it. The system
//  implementation reads snapshots through `HealthKitManager.shared` and builds the
//  same item the legacy sync builds. Health numbers and the canonical text live only in the encoded outbox
//  body and the request: nothing here describes, logs or prints an item.
//
import Foundation
import HealthKit

/// A JSON value kept exactly as the legacy sync would send it (numbers stay numbers, so re-encoding a stored
/// body makes the same bytes).
enum JSONValue: Codable, Sendable, Equatable {
    case null
    case bool(Bool)
    case int(Int)
    case double(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Int.self) {
            self = .int(value)
        } else if let value = try? container.decode(Double.self) {
            self = .double(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([JSONValue].self) {
            self = .array(value)
        } else {
            self = try .object(container.decode([String: JSONValue].self))
        }
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case let .bool(value): try container.encode(value)
        case let .int(value): try container.encode(value)
        case let .double(value): try container.encode(value)
        case let .string(value): try container.encode(value)
        case let .array(value): try container.encode(value)
        case let .object(value): try container.encode(value)
        }
    }

    /// From the loosely typed dictionaries HealthKitManager builds (Swift numbers, strings, nested dictionaries).
    init(any value: Any) {
        switch value {
        case let value as Bool: self = .bool(value)
        case let value as Int: self = .int(value)
        case let value as Double: self = .double(value)
        case let value as String: self = .string(value)
        case let value as [Any]: self = .array(value.map(JSONValue.init(any:)))
        case let value as [String: Any]: self = .object(value.mapValues(JSONValue.init(any:)))
        default: self = .null
        }
    }
}

/// One day of Health, in the item shape the brain wants (`daily_health_summary`).
struct HealthItem: Codable, Sendable, Equatable, CustomStringConvertible, CustomDebugStringConvertible {
    let providerObjectType: String
    /// The day key, `YYYY-MM-DD`.
    let providerObjectId: String
    let payload: [String: JSONValue]
    let canonicalType: String
    let canonicalText: String
    let normalizedData: [String: JSONValue]
    let occurredAt: String
    let parserVersion: String
    let normalizerVersion: String
    let contentType: String
    let metadata: [String: String]

    /// The day this item is for.
    var day: String {
        providerObjectId
    }

    /// Never prints a number or the text.
    var description: String {
        "HealthItem"
    }

    var debugDescription: String {
        "HealthItem"
    }

    /// The legacy item (`IntegrationsSyncService.syncHealthKitIfNeeded`), field for field.
    init(day: String, occurredAt: String, timeZone: String, canonicalText: String, normalized: [String: Any]) {
        var merged = normalized
        for (key, value) in ["day": day, "timezone": timeZone, "aggregation_window": "calendar_day"] where merged[key] == nil {
            merged[key] = value
        }
        let data = merged.mapValues(JSONValue.init(any:))
        providerObjectType = "daily_health_summary"
        providerObjectId = day
        payload = data
        canonicalType = "health_daily_summary"
        self.canonicalText = canonicalText
        normalizedData = data
        self.occurredAt = occurredAt
        parserVersion = "healthkit-v1"
        normalizerVersion = "health-daily-v1"
        contentType = "healthkit"
        metadata = ["source": "apple_health", "sync_day": day, "sync_scope": "daily"]
    }
}

/// Health, as the connector uses it.
protocol HealthSource: Sendable {
    /// Whether this device has Health at all (an iPad may not).
    func isAvailable() -> Bool
    /// Shows iOS's sheet. True only when it was answered and read access still reads as allowed.
    func requestAccess() async -> Bool
    /// Whether read access still reads as allowed (a person may have turned it off in iOS Settings).
    func hasAccess() async -> Bool
    /// One item per day that has a snapshot; a day with none is left out. `days` are start-of-day dates.
    func items(for days: [Date]) async -> [HealthItem]
}

/// Read denial and an empty Health store are indistinguishable. Only readable data is evidence of access;
/// no evidence leaves connection and cursors untouched, so a later grant can recover the history.
struct SystemHealthSource: HealthSource {
    var available: @Sendable () -> Bool = { HKHealthStore.isHealthDataAvailable() }
    var authorize: @Sendable () async -> Bool = { await SystemHealthSource.requestReadAccess() }
    var read: @Sendable ([Date]) async -> [HealthItem] = { await SystemHealthSource.readItems(for: $0) }
    var disableLegacySync: @Sendable () -> Void = { UserDefaults.standard.set(false, forKey: "healthKitEnabled") }

    func isAvailable() -> Bool {
        available()
    }

    func requestAccess() async -> Bool {
        guard isAvailable() else { return false }
        disableLegacySync()
        guard await authorize() else { return false }
        return await hasAccess()
    }

    func hasAccess() async -> Bool {
        guard isAvailable() else { return false }
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        let days = (0 ... HealthConnector.maxDays).compactMap { calendar.date(byAdding: .day, value: -$0, to: today) }
        for day in days where await items(for: [day]).isEmpty == false {
            return true
        }
        return false
    }

    func items(for days: [Date]) async -> [HealthItem] {
        await read(days).filter { Self.hasReadableData($0.normalizedData) }
    }

    static func hasReadableData(_ data: [String: JSONValue]) -> Bool {
        if case let .object(metrics) = data["metric_availability"], metrics.values.contains(.bool(true)) {
            return true
        }
        if case let .int(count) = data["workout_count"], count > 0 {
            return true
        }
        return false
    }

    private static func requestReadAccess() async -> Bool {
        let healthStore = HKHealthStore()
        let quantities: [HKQuantityTypeIdentifier] = [
            .stepCount, .activeEnergyBurned, .heartRate, .restingHeartRate, .heartRateVariabilitySDNN,
            .distanceWalkingRunning, .appleExerciseTime,
        ]
        var types = Set<HKObjectType>(quantities.compactMap { HKObjectType.quantityType(forIdentifier: $0) })
        types.insert(HKObjectType.workoutType())
        for identifier in [HKCategoryTypeIdentifier.sleepAnalysis, .mindfulSession] {
            if let type = HKObjectType.categoryType(forIdentifier: identifier) {
                types.insert(type)
            }
        }
        return await withCheckedContinuation { continuation in
            healthStore.requestAuthorization(toShare: nil, read: types) { completed, error in
                continuation.resume(returning: completed && error == nil)
            }
        }
    }

    private static func readItems(for days: [Date]) async -> [HealthItem] {
        var items: [HealthItem] = []
        for day in days {
            guard let snapshot = await HealthKitManager.shared.fetchDailyHealthSnapshot(for: day) else { continue }
            items.append(HealthItem(
                day: Self.dayKey(snapshot.day), occurredAt: ISO8601DateFormatter().string(from: snapshot.day),
                timeZone: TimeZone.current.identifier, canonicalText: snapshot.canonicalText, normalized: snapshot.normalizedData
            ))
        }
        return items
    }

    static func dayKey(_ date: Date, timeZone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }
}
