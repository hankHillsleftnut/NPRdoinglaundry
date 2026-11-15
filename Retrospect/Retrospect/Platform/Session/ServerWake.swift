import Foundation

extension Session {
    /// Wakes the server while the person is in Apple's (or Google's) sheet, so the sign-in call that follows
    /// meets a server that is already up (B.signin-retry, change 24).
    ///
    /// The server sleeps when idle and takes most of a minute to start; the sign-in call allows 20 seconds.
    /// `start` sends one cheap call the moment the sheet opens. `settled` lets the sign-in wait for that call,
    /// up to a limit, instead of sending Apple's one-time credential into a server that is still starting.
    /// A wake that fails changes nothing: the sign-in goes ahead and says what it finds.
    @MainActor
    final class ServerWake {
        private let ping: @Sendable () async -> Backend.HealthPing.Answer
        private let log: any Platform.LogSink
        private let pause: @Sendable (Duration) async -> Void
        private var running = false
        private var waiters: [UUID: CheckedContinuation<Void, Never>] = [:]

        init(
            ping: @escaping @Sendable () async -> Backend.HealthPing.Answer,
            log: any Platform.LogSink,
            pause: @escaping @Sendable (Duration) async -> Void = { try? await Task.sleep(for: $0) }
        ) {
            self.ping = ping
            self.log = log
            self.pause = pause
        }

        /// A wake call is out and has not answered yet.
        var isRunning: Bool {
            running
        }

        /// Sends the wake call. While one is out, another start does nothing.
        func start() {
            guard !running else { return }
            running = true
            Task { [ping] in
                let answer = await ping()
                finished(answer)
            }
        }

        /// Returns when the wake call that is out has answered, or after `limit`, whichever comes first;
        /// at once when none is out.
        func settled(within limit: Duration) async {
            guard running else { return }
            let id = UUID()
            await withCheckedContinuation { continuation in
                waiters[id] = continuation
                Task { [pause] in
                    await pause(limit)
                    release(id)
                }
            }
        }

        private func finished(_ answer: Backend.HealthPing.Answer) {
            running = false
            log.record(.serverWoken(status: answer.status, ms: answer.ms))
            let waiting = waiters
            waiters = [:]
            waiting.values.forEach { $0.resume() }
        }

        /// The limit passed for one waiter (a no-op if the wake already let it go).
        private func release(_ id: UUID) {
            waiters.removeValue(forKey: id)?.resume()
        }
    }
}
