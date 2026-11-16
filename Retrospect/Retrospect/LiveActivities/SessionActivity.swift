//
//  SessionActivity.swift
//  L-live (change 54, F164, F169, F170): the session Live Activity's data, shared by the app and the
//  widget extension. A session is a ticket for the person's own scheduled time ("admit one ·
//  saturday session"): new session → playing → listened. The hook is shown by default (F169); a
//  person can hide it, and then the plain line stands in. Tapping opens the episode.
//
import ActivityKit
import Foundation

struct SessionActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable, Sendable {
        enum Phase: String, Codable, Hashable, Sendable, CaseIterable {
            case ready, playing, listened
        }

        var phase: Phase
        /// One line about the person's week. Nil when they hid it (or the writer refused one).
        var hook: String?
        /// 1-based part being played, and how many parts.
        var part: Int
        var parts: Int
        /// While playing, the system draws the progress from these (no updates needed).
        var partStartedAt: Date?
        var partEndsAt: Date?

        init(phase: Phase, hook: String?, part: Int = 1, parts: Int = 1, partStartedAt: Date? = nil, partEndsAt: Date? = nil) {
            self.phase = phase
            self.hook = hook
            self.part = part
            self.parts = parts
            self.partStartedAt = partStartedAt
            self.partEndsAt = partEndsAt
        }
    }

    var episodeID: String
    /// The episode's title ("The week you kept choosing the river").
    var title: String
    var minutes: Int
    /// The person's window, as they named it ("saturday session").
    var window: String
    /// When the window closes: the ticket ends then (F280 row 12). Nil keeps it to its stale date.
    var windowEndsAt: Date?

    init(episodeID: String, title: String, minutes: Int, window: String, windowEndsAt: Date? = nil) {
        self.episodeID = episodeID
        self.title = title
        self.minutes = minutes
        self.window = window
        self.windowEndsAt = windowEndsAt
    }
}

/// The session card's words (spec §3 "Session"). Pure, so it is tested without ActivityKit.
enum SessionCopy {
    struct Lines: Equatable {
        /// The small line over the title ("admit one · saturday session"); nil while playing.
        let kicker: String?
        let title: String
        /// The stub's number and word ("12" "min", "2/4" "part").
        let stubNumber: String
        let stubWord: String
        let spoken: String
    }

    /// Relevance (F280): below capture, so a recording always takes the island.
    static let relevance: Double = 50
    /// After the window ends the ticket stays this long, then goes (HIG: 15 to 30 minutes).
    static let afterWindow: TimeInterval = 15 * 60

    static func lines(_ attributes: SessionActivityAttributes, _ state: SessionActivityAttributes.ContentState, stale: Bool = false) -> Lines {
        let minutes = "\(max(1, attributes.minutes))"
        if stale, state.phase == .ready {
            return Lines(
                kicker: attributes.window, title: "Still in Podcasts.", stubNumber: minutes, stubWord: "min",
                spoken: "Your \(attributes.window) is still in Podcasts."
            )
        }
        switch state.phase {
        case .ready:
            let title = hook(state.hook) ?? "Your \(attributes.window) is ready."
            return Lines(
                kicker: "admit one · \(attributes.window)",
                title: title,
                stubNumber: minutes,
                stubWord: "min",
                spoken: "A new \(attributes.window), \(minutes) minutes. \(title)"
            )
        case .playing:
            let parts = max(1, state.parts)
            let part = min(max(1, state.part), parts)
            return Lines(
                kicker: nil,
                title: attributes.title,
                stubNumber: "\(part)/\(parts)",
                stubWord: "part",
                spoken: "Playing \(attributes.title), part \(part) of \(parts)."
            )
        case .listened:
            return Lines(
                kicker: attributes.window,
                title: "Listened.",
                stubNumber: minutes,
                stubWord: "min",
                spoken: "You listened to \(attributes.title)."
            )
        }
    }

    /// The tap: the episode, as the router already reads it.
    static func link(_ attributes: SessionActivityAttributes) -> URL? {
        guard UUID(uuidString: attributes.episodeID) != nil else { return nil }
        return URL(string: "retrospect://episode/\(attributes.episodeID.lowercased())")
    }

    /// The island's compact trailing text ("12m").
    static func compact(_ attributes: SessionActivityAttributes) -> String {
        "\(max(1, attributes.minutes))m"
    }

    private static func hook(_ text: String?) -> String? {
        let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? nil : trimmed
    }
}
