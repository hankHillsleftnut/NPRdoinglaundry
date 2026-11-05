import Foundation

extension Platform.Repositories {
    protocol GoalsReading: Sendable {
        func close() async
        func lastRead() async -> Backend.Goals.ReadOut?
        func read() async throws -> Backend.Goals.ReadOut
    }

    /// Session memory only. Closing erases it and refuses every late answer.
    actor Goals: GoalsReading {
        private let client: any Backend.Sending
        private var closed = false
        private var kept: Backend.Goals.ReadOut?
        private var generation = 0

        init(client: any Backend.Sending) {
            self.client = client
        }

        func close() {
            closed = true
            generation += 1
            kept = nil
        }

        func lastRead() -> Backend.Goals.ReadOut? { kept }

        func read() async throws -> Backend.Goals.ReadOut {
            guard !closed else { throw CancellationError() }
            generation += 1
            let mine = generation
            let answer = try await client.send(Backend.Endpoints.GoalsRead())
            guard !closed, !Task.isCancelled else { throw CancellationError() }
            if mine == generation {
                kept = answer
            }
            return answer
        }
    }
}
