import AVFoundation
import Foundation
import os
import Speech

extension Platform {
    enum Speech {}
}

extension Platform.Speech {
    enum Access: Sendable { case allowed, denied }
    enum Availability: Sendable { case available, unavailable }
    enum Transcript: Equatable, Sendable {
        case partial(words: [String], final: Bool)
        /// An interruption or recognition failure ended the engine.
        case ended
    }

    @MainActor
    protocol Recognizing: AnyObject {
        var availability: Availability { get }
        func requestAccess() async -> Access
        func transcribe() -> AsyncStream<Transcript>
        /// Stop supplying audio, but let recognition deliver its final result before cancellation.
        func finish()
        func stop()
        /// The live input level, 0...1 (RMS of the latest buffer, eased); 0 when not listening.
        var level: Double { get }
        /// The person said no to the mic or to speech recognition (now or on an earlier launch).
        var isDenied: Bool { get }
    }

    /// Speech is always on-device. Missing models and the simulator fall back to typing.
    @MainActor
    final class Recognizer: Recognizing {
        private let recognizer: SFSpeechRecognizer?
        private var engine: AVAudioEngine?
        private var request: SFSpeechAudioBufferRecognitionRequest?
        private var task: SFSpeechRecognitionTask?
        private var continuation: AsyncStream<Transcript>.Continuation?
        private var interruption: NSObjectProtocol?
        private var generation = 0
        private var sessionActive = false
        /// Written on the audio thread, read on the main actor.
        private let meter = OSAllocatedUnfairLock(initialState: 0.0)

        var level: Double {
            meter.withLock { $0 }
        }

        /// Maps a buffer's RMS to 0...1 (speech sits well under full scale), easing down slower than up.
        nonisolated private static func level(of buffer: AVAudioPCMBuffer, previous: Double) -> Double {
            guard let samples = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return 0 }
            var sum: Float = 0
            for index in 0 ..< Int(buffer.frameLength) {
                sum += samples[index] * samples[index]
            }
            let rms = Double((sum / Float(buffer.frameLength)).squareRoot())
            let target = min(1, rms * 8)
            return target > previous ? target : previous * 0.8 + target * 0.2
        }

        /// Onboarding's spoken conversation: the session also plays, so Retro can talk while the mic is open (barge-in).
        private let conversation: Bool

        init(conversation: Bool = false) {
            self.conversation = conversation
            #if targetEnvironment(simulator)
                recognizer = nil
            #else
                recognizer = (Locale.preferredLanguages + ["en-US"])
                    .compactMap { SFSpeechRecognizer(locale: Locale(identifier: $0)) }
                    .first { $0.supportsOnDeviceRecognition }
            #endif
        }

        var availability: Availability {
            guard let recognizer, recognizer.supportsOnDeviceRecognition, recognizer.isAvailable,
                  AVAudioSession.sharedInstance().recordPermission != .denied
            else { return .unavailable }
            switch SFSpeechRecognizer.authorizationStatus() {
            case .denied, .restricted: return .unavailable
            default: return .available
            }
        }

        var isDenied: Bool {
            if AVAudioSession.sharedInstance().recordPermission == .denied {
                return true
            }
            switch SFSpeechRecognizer.authorizationStatus() {
            case .denied, .restricted: return true
            default: return false
            }
        }

        func requestAccess() async -> Access {
            guard availability == .available else { return .denied }
            let microphone = await withCheckedContinuation { continuation in
                AVAudioSession.sharedInstance().requestRecordPermission { continuation.resume(returning: $0) }
            }
            guard microphone else { return .denied }
            let speech = await withCheckedContinuation { continuation in
                SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
            }
            return speech == .authorized ? .allowed : .denied
        }

        func transcribe() -> AsyncStream<Transcript> {
            stop()
            let (stream, continuation) = AsyncStream.makeStream(of: Transcript.self)
            guard availability == .available, let recognizer,
                  AVAudioSession.sharedInstance().recordPermission == .granted,
                  SFSpeechRecognizer.authorizationStatus() == .authorized
            else {
                continuation.finish()
                return stream
            }
            self.continuation = continuation
            let current = generation
            do {
                let session = AVAudioSession.sharedInstance()
                if conversation {
                    try Platform.Speech.ConversationAudio.activate()
                } else {
                    try session.setCategory(.record, mode: .measurement, options: .duckOthers)
                    try session.setActive(true)
                }
                sessionActive = true
                let request = SFSpeechAudioBufferRecognitionRequest()
                request.requiresOnDeviceRecognition = true
                request.shouldReportPartialResults = true
                request.addsPunctuation = true
                self.request = request
                let engine = AVAudioEngine()
                self.engine = engine
                let input = engine.inputNode
                let meter = meter
                input.installTap(onBus: 0, bufferSize: 1024, format: input.outputFormat(forBus: 0)) { buffer, _ in
                    request.append(buffer)
                    meter.withLock { $0 = Self.level(of: buffer, previous: $0) }
                }
                task = recognizer.recognitionTask(with: request) { [weak self] result, error in
                    let words = result?.bestTranscription.segments.map(\.substring)
                    let final = result?.isFinal ?? false
                    let failed = error != nil
                    Task { @MainActor in
                        guard let self, self.generation == current else { return }
                        if let words { self.continuation?.yield(.partial(words: words, final: final)) }
                        if failed { self.interrupted() }
                    }
                }
                observeInterruptions(of: session, generation: current)
                engine.prepare()
                try engine.start()
            } catch {
                interrupted()
            }
            return stream
        }

        private func observeInterruptions(of session: AVAudioSession, generation current: Int) {
            interruption = NotificationCenter.default.addObserver(
                forName: AVAudioSession.interruptionNotification, object: session, queue: .main
            ) { [weak self] notification in
                guard let raw = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                      raw == AVAudioSession.InterruptionType.began.rawValue else { return }
                Task { @MainActor in
                    guard let self, self.generation == current else { return }
                    if self.conversation {
                        Platform.Speech.ConversationAudio.interrupted()
                    }
                    self.interrupted()
                }
            }
        }

        private func interrupted() {
            let output = continuation
            continuation = nil
            stop()
            output?.yield(.ended)
            output?.finish()
        }

        func finish() {
            engine?.stop()
            engine?.inputNode.removeTap(onBus: 0)
            engine = nil
            request?.endAudio()
        }

        func stop() {
            generation += 1
            if let interruption { NotificationCenter.default.removeObserver(interruption) }
            interruption = nil
            engine?.stop()
            engine?.inputNode.removeTap(onBus: 0)
            engine = nil
            request?.endAudio()
            task?.cancel()
            task = nil
            request = nil
            // The conversation's session stays on between turns (review PR #414 M1): `ConversationAudio.end()`
            // lets go of it once, when the conversation is over.
            if sessionActive, !conversation {
                try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            }
            sessionActive = false
            meter.withLock { $0 = 0 }
            continuation?.finish()
            continuation = nil
        }
    }
}
