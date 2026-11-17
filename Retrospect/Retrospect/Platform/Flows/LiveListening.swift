import Foundation

/// One person's on-device ear. Only closed, content-free events reach the log.
@MainActor
final class LiveListening: Flows.Listening {
    /// F47: five seconds of quiet after a finished answer end it, as if Done were tapped. Onboarding only
    /// (this ear belongs to the first run); the journal's voice never sends on a pause. The quiet a turn gets
    /// depends on its words (`VoiceRules.quiet(after:)`: longer after "um" or "hold on", shorter after "skip").
    static let quietAfter: Duration = VoiceTiming.acceptAfterQuiet
    static let finalResultWait: Duration = VoiceTiming.finalResultWait

    private let recognizer: any Platform.Speech.Recognizing
    /// F371: decides how long a quiet ends the turn, from the words (and later a model).
    private let turnEnding: any Platform.Speech.TurnEnding
    private let clock: any Clock<Duration>
    private let log: any Platform.LogSink
    private var access: Task<Platform.Speech.Access, Never>?
    private var refused = false
    /// F320: true from the first ask until the person has answered iOS's prompts.
    private(set) var isAskingAccess = false
    private var continuation: AsyncStream<Flows.Heard>.Continuation?
    private var reading: Task<Void, Never>?
    private var quiet: Task<Void, Never>?
    private var draining: Task<Void, Never>?
    private var isFinishing = false
    private var generation = 0
    private var started = false
    private var words: [String] = []

    /// The voice level, 0...1, while the mic is open (the waveform beside "listening…" moves with it).
    var level: Double? {
        started ? recognizer.level : nil
    }

    var availability: Platform.Speech.Availability {
        refused ? .unavailable : recognizer.availability
    }

    /// The person said no to the mic or to speech recognition (O6: the page says so, with a Settings link).
    var isRefused: Bool {
        refused || recognizer.isDenied
    }

    init(
        recognizer: any Platform.Speech.Recognizing,
        clock: any Clock<Duration> = ContinuousClock(),
        log: any Platform.LogSink = Platform.Log.SystemSink(),
        turnEnding: any Platform.Speech.TurnEnding = Platform.Speech.RuleTurnEnding()
    ) {
        self.turnEnding = turnEnding
        self.recognizer = recognizer
        self.clock = clock
        self.log = log
    }

    func listen() -> AsyncStream<Flows.Heard> {
        stop()
        let current = generation
        let (stream, continuation) = AsyncStream.makeStream(of: Flows.Heard.self)
        guard availability == .available else {
            log.record(.listening(.unavailable))
            continuation.finish()
            return stream
        }
        self.continuation = continuation
        continuation.onTermination = { [weak self] _ in
            Task { @MainActor in
                guard let self, self.generation == current else { return }
                self.stop()
            }
        }
        if access == nil {
            isAskingAccess = true
            access = Task {
                let answer = await recognizer.requestAccess()
                isAskingAccess = false
                return answer
            }
        }
        reading = Task { [weak self, access] in
            let granted = await access?.value
            guard let self, generation == current, !Task.isCancelled, !isFinishing else { return }
            guard granted == .allowed, recognizer.availability == .available else {
                refused = true
                log.record(.listening(.unavailable))
                stop()
                return
            }
            started = true
            log.record(.listening(.started))
            for await transcript in recognizer.transcribe() {
                guard generation == current, !Task.isCancelled else { return }
                if handle(transcript, current) {
                    return
                }
            }
            // A recognizer's final result never sends. Only Done ends the answer.
        }
        return stream
    }

    /// Returns true when the answer ended.
    private func handle(_ transcript: Platform.Speech.Transcript, _ current: Int) -> Bool {
        switch transcript {
        case let .partial(words, final):
            let changed = words != self.words
            // stable: the recogniser only added words; unstable: it went back and changed earlier ones
            let stable = words.count >= self.words.count && Array(words.prefix(max(self.words.count - 1, 0))) == Array(self.words.dropLast())
            self.words = words
            if changed {
                continuation?.yield(.partial(words))
            }
            if isFinishing {
                if final {
                    endAnswer()
                }
                return final
            }
            // noise: the same words again (a recogniser re-reading a hum) never hold the answer open
            guard changed else { return false }
            quiet?.cancel()
            quiet = nil
            if !words.isEmpty {
                waitForQuiet(current, for: turnEnding.quiet(after: words, stable: stable))
            }
            return false
        case .ended:
            if isFinishing {
                endAnswer()
                return true
            }
            guard !words.isEmpty else { return false }
            timeOut()
            return true
        }
    }

    private static func sleepQuiet<C: Clock>(on clock: C, for grace: Duration) async throws where C.Duration == Duration {
        try await clock.sleep(until: clock.now.advanced(by: grace), tolerance: nil)
    }

    private func waitForQuiet(_ current: Int, for grace: Duration) {
        let clock = clock
        quiet = Task { [weak self] in
            do {
                try await Self.sleepQuiet(on: clock, for: grace)
            } catch { return }
            guard let self, generation == current, !Task.isCancelled else { return }
            // F365: still a voice at the mic (a word not yet recognised)? Then they are not done: wait in short
            // slices until it is quiet, never past the cap. New words restart the quiet anyway.
            var held: Duration = .zero
            while recognizer.level > VoiceTiming.stillTalkingLevel, held < VoiceTiming.stillTalkingLongest {
                do {
                    try await Self.sleepQuiet(on: clock, for: VoiceTiming.stillTalkingSlice)
                } catch { return }
                guard generation == current, !Task.isCancelled else { return }
                held += VoiceTiming.stillTalkingSlice
            }
            quiet = nil
            finish()
        }
    }

    func finish() {
        guard continuation != nil, !isFinishing else { return }
        isFinishing = true
        quiet?.cancel()
        quiet = nil
        recognizer.finish()
        let clock = clock
        let current = generation
        draining = Self.drain(on: clock) { [weak self] in
            guard let self, generation == current else { return }
            endAnswer()
        }
    }

    private static func drain<C: Clock>(on clock: C, finished: @escaping @MainActor () -> Void) -> Task<Void, Never> where C.Duration == Duration {
        let deadline = clock.now.advanced(by: Self.finalResultWait)
        return Task {
            do {
                try await clock.sleep(until: deadline, tolerance: nil)
            } catch { return }
            guard !Task.isCancelled else { return }
            finished()
        }
    }

    private func endAnswer() {
        let output = continuation
        continuation = nil
        stop()
        output?.yield(.ended)
        output?.finish()
    }

    private func timeOut() {
        let output = continuation
        let kept = words
        continuation = nil
        stop()
        output?.yield(.timedOut(kept))
        output?.finish()
    }

    func stop() {
        generation += 1
        draining?.cancel()
        draining = nil
        isFinishing = false
        quiet?.cancel()
        quiet = nil
        reading?.cancel()
        reading = nil
        if started {
            recognizer.stop()
            log.record(.listening(.ended))
        }
        started = false
        words = []
        continuation?.finish()
        continuation = nil
    }
}
