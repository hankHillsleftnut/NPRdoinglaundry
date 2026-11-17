import AVFoundation
import Foundation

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
    }

    /// The audio session a spoken conversation needs: play and record, so the voice and the ear share one session
    /// and handing the floor over never changes the route. F339: the two are never on at once (the questions model
    /// closes the ear before Retro speaks and opens it after); `VoiceRules.withoutEcho` stays as a second guard.
    enum ConversationAudio {
        static func activate() throws {
            let session = AVAudioSession.sharedInstance()
            if session.category != .playAndRecord {
                try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .duckOthers, .allowBluetoothA2DP])
            }
            try session.setActive(true)
        }
    }
}

extension Platform.Speech.Speaking {
    func prepare(_: [String]) {}
}
