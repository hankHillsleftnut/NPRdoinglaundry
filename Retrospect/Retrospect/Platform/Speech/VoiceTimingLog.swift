import Foundation
import os

extension Platform.Speech {
    /// F365: where the time goes between the person's last word and Retro's voice, in debug builds only
    /// (Console: subsystem com.shauryanarang.Retrospect, category voice-timing). Numbers and fixed labels, never words.
    enum TimingLog {
        enum Step: String, Sendable {
            /// The last word heard → the answer accepted (the quiet, the drain and the save).
            case quiet = "last word to accepted"
            /// The answer accepted → the reflection's text in hand.
            case written = "accepted to reflection text"
            /// The answer accepted → Retro's acknowledgement started (only when the reflection was slow).
            case acknowledged = "accepted to acknowledgement"
            /// A line asked for → its audio starting to play.
            case audio = "line asked to audio start"
            /// The last word heard → Retro's reflection asked of the voice (the whole wait, less the audio).
            case whole = "last word to reflection said"
        }

        /// Kept for tests and for a debug read-out; the newest last.
        struct Mark: Equatable, Sendable {
            let step: Step
            let ms: Int
            let note: String
        }

        @MainActor static var recent: [Mark] = []

        @MainActor
        static func note(_ step: Step, from start: ContinuousClock.Instant?, note: String = "") {
            #if DEBUG
                guard let start else { return }
                let elapsed = ContinuousClock.now - start
                let ms = Int(elapsed.components.seconds) * 1000 + Int(elapsed.components.attoseconds / 1_000_000_000_000_000)
                recent.append(Mark(step: step, ms: ms, note: note))
                if recent.count > 60 {
                    recent.removeFirst(recent.count - 60)
                }
                logger.debug("voice timing: \(step.rawValue, privacy: .public) \(ms) ms \(note, privacy: .public)")
            #endif
        }

        private static let logger = Logger(subsystem: "com.shauryanarang.Retrospect", category: "voice-timing")
    }
}
