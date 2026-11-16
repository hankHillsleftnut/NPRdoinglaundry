//
//  CaptureActivity.swift
//  L-live (changes 53, F163, F170): the capture Live Activity's data, shared by the app and the widget
//  extension. A thought is taken down (recording), handed to Retro (processing), then stamped with
//  where it went (filed) or kept without a place yet (saved). A note the journal couldn't take yet
//  stays on the phone and says so (kept). The words of every state live here, as
//  one pure table, so the lock screen, the island, StandBy and the tests read the same lines.
//  Privacy (spec §5): the card never shows what was said, only a place from a short safe list.
//
import ActivityKit
import Foundation

struct CaptureActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable, Sendable {
        enum Phase: String, Codable, Hashable, Sendable, CaseIterable {
            case recording, processing, filed, saved, kept, failed
        }

        var phase: Phase
        /// When the mic started: the system ticks the timer from here (no update needed while recording).
        var startedAt: Date
        /// The recording's length, once it stopped.
        var length: TimeInterval?
        /// "work", "health"…: where Retro filed it (filed only).
        var label: String?
        /// The saved entry, for the tap (filed and saved).
        var entryID: String?

        init(phase: Phase, startedAt: Date, length: TimeInterval? = nil, label: String? = nil, entryID: String? = nil) {
            self.phase = phase
            self.startedAt = startedAt
            self.length = length
            self.label = label
            self.entryID = entryID
        }
    }

    /// Which way in started it (LA0: "background", "dynamic", "app", "control"). Never shown.
    var route: String
}

/// The capture card's words and limits (spec §3 "Capture"). Pure, so it is tested without ActivityKit.
enum CaptureCopy {
    /// A recording stops by itself after five minutes.
    static let recordingCap: TimeInterval = 5 * 60
    /// "Processing" never stays up longer than this: without a label it becomes "saved".
    static let processingLimit: TimeInterval = 60
    /// "Processing" stays at least this long, so it can be read before the stamp lands.
    static let processingDwell: TimeInterval = 1.6
    /// The filed stamp stays on the island this long before the activity ends (then lock screen only).
    static let islandStamp: TimeInterval = 3
    /// A filed or saved card ends itself after four minutes.
    static let linger: TimeInterval = 4 * 60

    struct Lines: Equatable {
        /// The slip's big serif line.
        let title: String
        /// The small line under it.
        let detail: String
        /// The stub's small word under the number ("rec", "kept"); nil when the stub shows a stamp.
        let stubWord: String?
        /// What VoiceOver reads for the whole card.
        let spoken: String
    }

    /// Relevance (F280): capture outranks a session ticket, so the recording always takes the island
    /// and the top of the lock screen (App Review 2.5.14: a visible sign while recording).
    static let relevance: Double = 100

    static func lines(for state: CaptureActivityAttributes.ContentState, stale: Bool = false) -> Lines {
        // past its stale date the card stops promising: the note is kept on the phone (F280 row 11)
        if stale, state.phase == .recording || state.phase == .processing {
            return onPhone
        }
        return switch state.phase {
        case .recording:
            Lines(
                title: "Taking this down.",
                detail: "a thought for retro",
                stubWord: "rec",
                spoken: "Recording a thought for Retro."
            )
        case .processing:
            Lines(
                title: "Retro recorded this thought.",
                detail: "it's being processed",
                stubWord: "kept",
                spoken: "Retro recorded this thought. It's being processed."
            )
        case .filed:
            Lines(
                title: "Under \(place(state.label)).",
                detail: "just now · tap to see it",
                stubWord: nil,
                spoken: "Filed under \(place(state.label)). Tap to see it."
            )
        case .saved:
            Lines(
                title: "Saved to your journal.",
                detail: "just now · tap to see it",
                stubWord: "kept",
                spoken: "Saved to your journal. Tap to see it."
            )
        case .kept:
            // the journal hasn't taken it yet (signed out, or the app isn't up): never "in your journal"
            onPhone
        case .failed:
            Lines(
                title: "Couldn't hear you.",
                detail: "open retrospect to record it",
                stubWord: nil,
                spoken: "Couldn't record. Open Retrospect to record it."
            )
        }
    }

    /// The note is on the phone, not in the journal yet: a stale card, or one nobody could take.
    private static let onPhone = Lines(
        title: "Saved on your phone.", detail: "open retrospect to check", stubWord: "kept",
        spoken: "Saved on your phone. Open Retrospect to check."
    )

    /// The island's short trailing word: the place, "saved", or nothing while the timer runs.
    static func islandWord(for state: CaptureActivityAttributes.ContentState) -> String? {
        switch state.phase {
        case .recording: nil
        case .processing: "kept"
        case .filed: place(state.label)
        case .saved, .kept: "saved"
        case .failed: "mic off"
        }
    }

    /// 0:42, 4:05. Rounds down, as the system timer does.
    static func clock(_ seconds: TimeInterval) -> String {
        let whole = max(0, Int(seconds))
        return "\(whole / 60):" + String(format: "%02d", whole % 60)
    }

    private static func place(_ label: String?) -> String {
        let trimmed = label?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? "your journal" : trimmed
    }

    /// The tap: the saved entry (the journal shows it); nil opens the app where it was.
    static func link(for state: CaptureActivityAttributes.ContentState) -> URL? {
        guard let id = state.entryID, UUID(uuidString: id) != nil else { return nil }
        return URL(string: "retrospect://entry/\(id.lowercased())")
    }
}
