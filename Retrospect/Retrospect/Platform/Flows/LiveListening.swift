import Foundation

/// One person's on-device ear. Only closed, content-free events reach the log.
@MainActor
final class LiveListening: Flows.Listening {
    static let quietAfter: Duration = .seconds(4)
    static let timeoutAfter: Duration = .seconds(20)
    static let finalResultWait: Duration = .milliseconds(500)

    private let recognizer: any Platform.Speech.Recognizing
    private let clock: any Clock<Duration>
    private let log: any Platform.LogSink
    private var access: Task<Platform.Speech.Access, Never>?
    private var refused = false
    private var continuation: AsyncStream<Flows.Heard>.Continuation?
    private var reading: Task<Void, Never>?
    private var quiet: Task<Void, Never>?
    private var draining: Task<Void, Never>?
    private var isFinishing = false
    private var generation = 0
    private var started = false
    private var words: [String] = []

    var availability: Platform.Speech.Availability {
        refused ? .unavailable : recognizer.availability
    }

    init(
        recognizer: any Platform.Speech.Recognizing,
        clock: any Clock<Duration> = ContinuousClock(),
        log: any Platform.LogSink = Platform.Log.SystemSink()
    ) {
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
            access = Task { await recognizer.requestAccess() }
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
            self.words = words
            continuation?.yield(.partial(words))
            if isFinishing {
                if final {
                    endAnswer()
                }
                return final
            }
            quiet?.cancel()
            quiet = nil
            if !words.isEmpty {
                waitForQuiet(current)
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

    private static func waitForQuiet<C: Clock>(_ clock: C, hint: @MainActor () -> Void) async throws where C.Duration == Duration {
        let start = clock.now
        try await clock.sleep(until: start.advanced(by: quietAfter), tolerance: nil)
        try Task.checkCancellation()
        hint()
        try await clock.sleep(until: start.advanced(by: timeoutAfter), tolerance: nil)
    }

    private func waitForQuiet(_ current: Int) {
        let clock = clock
        quiet = Task { [weak self] in
            do {
                try await Self.waitForQuiet(clock) { [weak self] in
                    guard let self, generation == current else { return }
                    continuation?.yield(.paused)
                }
            } catch { return }
            guard let self, generation == current, !Task.isCancelled else { return }
            timeOut()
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
