import Foundation

extension Flows {
    enum BriefShape: Equatable, Sendable {
        case big, compact, mini, done

        static func resolve(_ record: BriefShapeRecord?, now: Date) -> BriefShape {
            guard let record else { return .big }
            if record.doneAt != nil {
                return .done
            }
            if record.startedAt != nil {
                return .mini
            }
            if record.looks >= BriefShapeRules.looksUntilCompact
                || now.timeIntervalSince(record.firstSeenAt) >= BriefShapeRules.hoursUntilCompact {
                return .compact
            }
            return .big
        }
    }

    enum BriefShapeRules {
        static let looksUntilCompact = 3
        static let hoursUntilCompact: TimeInterval = 8 * 60 * 60
        static let doneShare = 0.9
    }

    struct BriefShapeRecord: Equatable, Sendable {
        var briefID: String
        var firstSeenAt: Date
        var looks: Int
        var startedAt: Date?
        var positionSeconds: Double
        var durationSeconds: Double?
        var doneAt: Date?

        enum Event: Sendable {
            case look
            case started
            case progressed(seconds: Double, duration: Double?)
            case ended
        }

        static func fresh(briefID: String, at: Date) -> Self {
            Self(briefID: briefID, firstSeenAt: at, looks: 0, positionSeconds: 0)
        }

        func applying(_ event: Event, at: Date) -> Self {
            var next = self
            switch event {
            case .look:
                next.looks += 1
            case .started:
                next.startedAt = next.startedAt ?? at
            case let .progressed(seconds, duration):
                next.positionSeconds = max(next.positionSeconds, seconds)
                next.durationSeconds = duration ?? next.durationSeconds
                if let duration = next.durationSeconds, duration > 0,
                   next.positionSeconds >= duration * BriefShapeRules.doneShare {
                    next.doneAt = next.doneAt ?? at
                }
            case .ended:
                next.doneAt = next.doneAt ?? at
            }
            return next
        }
    }

    protocol BriefShapeStore: AnyObject, Sendable {
        func record(for briefID: String) async -> BriefShapeRecord?
        func note(_ event: BriefShapeRecord.Event, briefID: String) async
    }

    /// The journal's unfinished words on this phone (J3), in the signed-in person's own store: kept across an
    /// app kill, cleared on done or discard, erased with the store on Log Out. Never sent, never logged.
    protocol JournalDraftStore: AnyObject, Sendable {
        /// The kept words, or nil when there are none (or the store can't be read).
        func journalDraft() async -> String?
        /// Keeps `text` as the draft, replacing the last one.
        func keepJournalDraft(_ text: String) async
        /// Forgets the draft.
        func clearJournalDraft() async
    }
}
