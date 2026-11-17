import AVFoundation
import Foundation
import os

extension Platform.Speech {
    /// How a line of Retro's ended.
    enum Spoken: Equatable, Sendable {
        /// Said out loud, to its end.
        case heard
        /// There was no audio for it (the voice door failed or is off): the page shows the words silently.
        case silent
        /// Stopped part-way (a tap cut in, typing, the page leaving).
        case stopped
    }

    /// Retro's voice (WK.onboarding-voice). F338 (founder, 16 Nov): "We should never use iPhone TTS for this. It
    /// should be like a real voice." The one voice is `ServerVoice` (the server's voice door); there is no
    /// on-device synthesizer behind this protocol, and a line with no audio is `.silent`, never spoken by the phone.
    /// Nothing said is logged.
    @MainActor
    protocol Speaking: AnyObject {
        /// Says `text` and returns when it has been said, could not be, or was stopped.
        @discardableResult
        func speak(_ text: String) async -> Spoken
        /// Stops at once (a tap cutting in, typing, the page leaving).
        func stop()
        /// Lines that will be said soon and are the same for everyone (the questions, Retro's stock lines): get
        /// their audio ready now, so each starts the moment it is asked for.
        func prepare(_ lines: [String])
        /// A line that will probably be said in a moment and is this person's own (a reflection): get its audio
        /// now, for one use. Never kept.
        func warm(_ line: String)
        /// The conversation is over for now (the page left, the mic was turned off, the app went away): stop, and
        /// let go of what was held for it (the audio session).
        func rest()
    }

    /// The audio session a spoken conversation needs: play and record, so the voice and the ear share one session.
    /// F339: the two are never on at once (the questions model closes the ear before Retro speaks and opens it
    /// after); `VoiceRules.withoutEcho` stays as a second guard.
    /// Review PR #414 M1: the session is switched on ONCE and stays on for the whole conversation. Handing the floor
    /// between the voice and the ear only stops and starts the mic's engine; the session is never switched off and
    /// on per turn (that made other apps' audio pump and blocked the main thread at every hand-over). `end()` lets
    /// go of it when the conversation is over, off the main thread.
    enum ConversationAudio {
        private static let active = OSAllocatedUnfairLock(initialState: false)
        private static let queue = DispatchQueue(label: "retro.conversation-audio", qos: .userInitiated)

        /// Whether this conversation holds the session (for tests and the ear).
        static var isActive: Bool {
            active.withLock { $0 }
        }

        /// On, once. Already on: nothing is touched.
        static func activate() throws {
            guard !isActive else { return }
            // the flag first (review PR #417 L1): an `end()` still waiting on its queue then sees the session in use
            active.withLock { $0 = true }
            do {
                let session = AVAudioSession.sharedInstance()
                if session.category != .playAndRecord {
                    try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .duckOthers, .allowBluetoothA2DP])
                }
                try session.setActive(true)
            } catch {
                active.withLock { $0 = false }
                throw error
            }
        }

        /// The conversation is over (the page left, the mic was turned off, the app went away): other apps get
        /// their audio back. Off the main thread: letting go can take tens of milliseconds.
        static func end() {
            let wasActive = active.withLock { held in
                let was = held
                held = false
                return was
            }
            guard wasActive else { return }
            queue.async {
                // a new conversation may have started since: then the session is in use again and stays on
                guard !isActive else { return }
                try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            }
        }

        /// The system took the session (a call, an alarm): the next line or listen switches it on again.
        static func interrupted() {
            active.withLock { $0 = false }
        }
    }
}

extension Platform.Speech.Speaking {
    func prepare(_: [String]) {}

    func warm(_: String) {}

    func rest() {
        stop()
    }
}
