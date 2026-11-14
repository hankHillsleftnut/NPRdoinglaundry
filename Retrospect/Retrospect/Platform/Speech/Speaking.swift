import AVFoundation
import Foundation

extension Platform.Speech {
    /// Retro's voice (WK.onboarding-voice). v0 is the phone's own synthesizer (`SystemVoice`); a server voice
    /// replaces it behind this protocol later. Nothing said is logged.
    @MainActor
    protocol Speaking: AnyObject {
        /// Says `text` and returns when it has been said, or was stopped.
        func speak(_ text: String) async
        /// Stops at once (barge-in, typing, the page leaving).
        func stop()
    }

    /// The audio session a spoken conversation needs: play and record at once, so the person can talk over Retro.
    /// Retro's own voice heard back is dropped by `VoiceRules.withoutEcho`. One place, shared by the ear and the voice.
    enum ConversationAudio {
        static func activate() throws {
            let session = AVAudioSession.sharedInstance()
            if session.category != .playAndRecord {
                try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .duckOthers, .allowBluetoothA2DP])
            }
            try session.setActive(true)
        }
    }

    /// The on-device synthesizer, in the phone's voice for the person's language.
    @MainActor
    final class SystemVoice: NSObject, Speaking, AVSpeechSynthesizerDelegate {
        private let synthesizer = AVSpeechSynthesizer()
        private var waiting: [ObjectIdentifier: CheckedContinuation<Void, Never>] = [:]

        override init() {
            super.init()
            synthesizer.delegate = self
        }

        func speak(_ text: String) async {
            guard !text.isEmpty else { return }
            try? ConversationAudio.activate()
            let utterance = AVSpeechUtterance(string: text)
            utterance.voice = AVSpeechSynthesisVoice(language: Locale.preferredLanguages.first)
            let key = ObjectIdentifier(utterance)
            await withCheckedContinuation { continuation in
                waiting[key] = continuation
                synthesizer.speak(utterance)
            }
        }

        func stop() {
            synthesizer.stopSpeaking(at: .immediate)
            resumeAll()
        }

        private func resumeAll() {
            let all = waiting.values
            waiting = [:]
            all.forEach { $0.resume() }
        }

        nonisolated func speechSynthesizer(_: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
            let key = ObjectIdentifier(utterance)
            Task { @MainActor in self.finish(key) }
        }

        nonisolated func speechSynthesizer(_: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
            let key = ObjectIdentifier(utterance)
            Task { @MainActor in self.finish(key) }
        }

        private func finish(_ key: ObjectIdentifier) {
            waiting.removeValue(forKey: key)?.resume()
        }
    }
}
