import Foundation

/// The live privacy page's silent wait. Nothing is spoken, sent or logged.
@MainActor
final class TimedReadAloud: PrivacyReadAloud {
    static let length: Duration = .seconds(8)

    private let clock: any Clock<Duration>
    private var reading: Task<Bool, Never>?

    init(clock: any Clock<Duration>) {
        self.clock = clock
    }

    func read() async -> Bool {
        let clock = clock
        let wait = Task {
            do {
                try await clock.sleep(for: Self.length)
                return !Task.isCancelled
            } catch {
                return false
            }
        }
        reading = wait
        defer { reading = nil }
        return await withTaskCancellationHandler {
            let finished = await wait.value
            return finished && !Task.isCancelled
        } onCancel: {
            wait.cancel()
        }
    }

    func stop() {
        reading?.cancel()
    }
}
