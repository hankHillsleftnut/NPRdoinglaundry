//
//  CaptureAttemptLog.swift
//  L-live LA0: every press of the Action button, the Control or a shortcut leaves one line here
//  (the route, whether the phone was locked, what happened), so the phone test has an answer even
//  when nothing shows. Kept on the phone only (the last 40), shown by the DEBUG overlay and the
//  launcher's liveActivities `log`. Holds no words and no audio.
//
import Foundation

extension Platform.Capture {
    struct Attempt: Codable, Equatable, Sendable {
        enum Outcome: String, Codable, Sendable {
            case recording, refusedMic, noMicPermission, noRecorder, saved, filed, keptOnPhone, busy, noLiveActivity
        }

        let at: Date
        let route: String
        let locked: Bool
        let outcome: Outcome
        let detail: String?
    }

    enum AttemptLog {
        static let key = "capture.attempts.v1"
        static let limit = 40

        static func append(_ attempt: Attempt, to defaults: UserDefaults = .standard) {
            var all = read(from: defaults)
            all.append(attempt)
            if all.count > limit {
                all.removeFirst(all.count - limit)
            }
            if let data = try? JSONEncoder().encode(all) {
                defaults.set(data, forKey: key)
            }
        }

        static func read(from defaults: UserDefaults = .standard) -> [Attempt] {
            guard let data = defaults.data(forKey: key) else { return [] }
            return (try? JSONDecoder().decode([Attempt].self, from: data)) ?? []
        }

        /// One line per attempt for the overlay: "21:40 background locked → recording".
        static func line(_ attempt: Attempt) -> String {
            let time = attempt.at.formatted(date: .omitted, time: .shortened)
            let lock = attempt.locked ? "locked" : "unlocked"
            let detail = attempt.detail.map { " (\($0))" } ?? ""
            return "\(time) \(attempt.route) \(lock) → \(attempt.outcome.rawValue)\(detail)"
        }
    }
}
