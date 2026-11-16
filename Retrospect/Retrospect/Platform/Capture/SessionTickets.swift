//
//  SessionTickets.swift
//  L-live (change 54, F164, F169): the session Live Activity from the app's side.
//  - `SessionWindow`: the suggested time, learned from when the person already uses the app
//    (F169: "a suggested scheduled time we notice from his habits, changeable in settings").
//    The settings row is LA7; this is the suggestion it will show.
//  - `SessionTickets`: starts, advances and ends the ticket locally (the DEBUG trigger and,
//    later, the in-app opt-in's first ticket, which Apple's staff advise starting from the app).
//  - `PushToStart`: the start-token registration, built and held behind a flag that is off until
//    the founder's APNs key and the backend's second token kind exist (LA5/LA6).
//
import ActivityKit
import Foundation

extension Platform.Capture {
    enum SessionWindow {
        struct Slot: Hashable, Sendable {
            /// Calendar weekday: 1 Sunday … 7 Saturday.
            let weekday: Int
            let hour: Int
        }

        /// Saturday 9:00, when nothing has been noticed yet.
        static let fallback = Slot(weekday: 7, hour: 9)
        /// Downtime: weekend mornings (spec §3, "Saturday morning, coffee").
        static let weekend: Set<Int> = [1, 7]
        static let mornings = 7 ... 11
        /// Fewer moments than this and the fallback stands.
        static let enough = 3

        /// The weekend-morning hour the person uses the app most; the earlier slot wins a tie.
        static func suggest(from moments: [Date], calendar: Calendar) -> Slot {
            var counts: [Slot: Int] = [:]
            for moment in moments {
                let parts = calendar.dateComponents([.weekday, .hour], from: moment)
                guard let weekday = parts.weekday, let hour = parts.hour, weekend.contains(weekday), mornings.contains(hour) else { continue }
                counts[Slot(weekday: weekday, hour: hour), default: 0] += 1
            }
            let ranked = counts.filter { $0.value >= enough }.sorted { lhs, rhs in
                if lhs.value != rhs.value {
                    return lhs.value > rhs.value
                }
                // Saturday before Sunday, then the earlier hour
                let left = (lhs.key.weekday == 7 ? 0 : 1, lhs.key.hour)
                let right = (rhs.key.weekday == 7 ? 0 : 1, rhs.key.hour)
                return left < right
            }
            return ranked.first?.key ?? fallback
        }

        /// What the ticket calls it: "saturday session".
        static func name(_ slot: Slot) -> String {
            slot.weekday == 1 ? "sunday session" : "saturday session"
        }
    }

    @MainActor
    enum SessionTickets {
        /// Starts a ticket (new session). Shown at once; nothing is sent anywhere.
        /// How long a ticket's window stays open when the caller gives no end (spec §3).
        static let window: TimeInterval = 60 * 60

        @discardableResult
        static func start(_ attributes: SessionActivityAttributes, hook: String?) -> Bool {
            guard ActivityAuthorizationInfo().areActivitiesEnabled else { return false }
            var attributes = attributes
            let ends = attributes.windowEndsAt ?? Date().addingTimeInterval(window)
            attributes.windowEndsAt = ends
            let state = SessionActivityAttributes.ContentState(phase: .ready, hook: hook)
            // stale at the window's end ("Still in Podcasts."), and ended then (F280 rows 11, 12)
            let content = ActivityContent(state: state, staleDate: ends, relevanceScore: SessionCopy.relevance)
            guard let activity = try? Activity.request(attributes: attributes, content: content, pushType: nil) else { return false }
            scheduleEnd(activity, at: ends)
            return true
        }

        static func update(_ state: SessionActivityAttributes.ContentState, episodeID: String) async {
            for activity in Activity<SessionActivityAttributes>.activities where activity.attributes.episodeID == episodeID {
                await activity.update(ActivityContent(state: state, staleDate: activity.attributes.windowEndsAt, relevanceScore: SessionCopy.relevance))
            }
        }

        /// The ticket follows the one player: playing with the system-drawn progress, or back to ready when paused.
        static func follow(playback: Platform.Media.LivePlayback, episodeID: String) async {
            guard let ticket = Activity<SessionActivityAttributes>.activities.first(where: { $0.attributes.episodeID == episodeID }) else { return }
            var state = ticket.content.state
            if playback.state == .playing, let duration = playback.duration, duration > 0 {
                let start = Date().addingTimeInterval(-playback.position)
                state.phase = .playing
                state.partStartedAt = start
                state.partEndsAt = start.addingTimeInterval(duration)
            } else {
                state.phase = .ready
            }
            await update(state, episodeID: episodeID)
        }

        /// Ends every ticket whose window is over (on launch and when the app comes forward), and
        /// schedules the end while the app runs. The system's stale date covers the time in between.
        static func endExpired(now: Date = Date()) async {
            for activity in Activity<SessionActivityAttributes>.activities {
                guard let ends = activity.attributes.windowEndsAt, ends <= now else { continue }
                await activity.end(nil, dismissalPolicy: .after(ends.addingTimeInterval(SessionCopy.afterWindow)))
            }
        }

        private static func scheduleEnd(_ activity: Activity<SessionActivityAttributes>, at ends: Date) {
            Task {
                try? await Task.sleep(for: .seconds(max(0, ends.timeIntervalSinceNow)))
                await activity.end(nil, dismissalPolicy: .after(ends.addingTimeInterval(SessionCopy.afterWindow)))
            }
        }

        /// "Listened" shows for a moment, then the ticket goes.
        static func finish(episodeID: String) async {
            for activity in Activity<SessionActivityAttributes>.activities where activity.attributes.episodeID == episodeID {
                var state = activity.content.state
                state.phase = .listened
                await activity.end(ActivityContent(state: state, staleDate: nil), dismissalPolicy: .after(Date().addingTimeInterval(8)))
            }
        }

        static func endAll() async {
            for activity in Activity<SessionActivityAttributes>.activities {
                await activity.end(nil, dismissalPolicy: .immediate)
            }
            for activity in Activity<CaptureActivityAttributes>.activities {
                await activity.end(nil, dismissalPolicy: .immediate)
            }
        }
    }

    /// Push-to-start (iOS 17.2+): the token the server needs to start a ticket. Held, never sent,
    /// while `isOn` is false (the default): the backend has no second token kind yet.
    enum PushToStart {
        static let flagKey = "liveActivity.pushToStart"

        static var isOn: Bool {
            UserDefaults.standard.bool(forKey: flagKey)
        }

        /// The body for `POST /v2/devices` once the door takes a second kind (spec §1, row "Push tokens").
        struct Registration: Encodable, Equatable, Sendable {
            let token: String
            let kind: String
            let activity: String
            let environment: String
            let appVersion: String
        }

        static func registration(token: Data, environment: String, appVersion: String) -> Registration {
            Registration(
                token: token.map { String(format: "%02x", $0) }.joined(),
                kind: "liveActivityStart",
                activity: "SessionActivityAttributes",
                environment: environment,
                appVersion: appVersion
            )
        }

        /// Watches the start token while the flag is on; each new token goes to `send`.
        static func watch(environment: String, appVersion: String, send: @escaping @Sendable (Registration) async -> Void) -> Task<Void, Never>? {
            guard isOn else { return nil }
            return Task {
                for await token in Activity<SessionActivityAttributes>.pushToStartTokenUpdates {
                    await send(registration(token: token, environment: environment, appVersion: appVersion))
                }
            }
        }
    }
}
