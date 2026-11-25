import Foundation
import Observation

extension Flows {
    struct GoalsRead: Sendable, Equatable {
        let asOf: Date
        let lines: [Line]

        struct Line: Sendable, Equatable {
            let key: String
            let text: String
            let isGuess: Bool
            let evidence: [Evidence]
        }

        struct Evidence: Sendable, Equatable {
            let kind: String
            let at: Date
            let text: String
        }

        init(_ read: Backend.Goals.Read) {
            asOf = read.asOf
            lines = read.lines.map { line in
                Line(key: line.key, text: line.text, isGuess: line.guess, evidence: line.basedOn.map {
                    Evidence(kind: $0.kind, at: $0.at, text: $0.text)
                })
            }
        }
    }
}

@MainActor
@Observable
final class LiveGoalsData {
    enum State: Sendable, Equatable {
        case loading
        case content(Flows.GoalsRead)
        case empty
        case offline(Flows.GoalsRead?)
        case failed(Flows.Failure)

        var read: Flows.GoalsRead? {
            switch self {
            case let .content(read), let .offline(read?): read
            default: nil
            }
        }
    }

    private(set) var state: State = .loading
    /// The newest look got no answer from the server (`.unreachable`): what is shown may be old, so the look is still owed.
    @ObservationIgnored private(set) var wentUnanswered = false
    @ObservationIgnored private let repository: any Platform.Repositories.GoalsReading
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var stopped = false

    init(repository: any Platform.Repositories.GoalsReading) {
        self.repository = repository
    }

    func load() async {
        guard !stopped else { return }
        generation += 1
        let mine = generation
        if case .loading = state {
            let kept = await repository.lastRead()
            guard !stopped, mine == generation else { return }
            if let kept {
                show(kept)
            }
        }
        await fetch(generation: mine)
    }

    func refresh() async {
        guard !stopped else { return }
        generation += 1
        await fetch(generation: generation)
    }

    func stop() async {
        stopped = true
        generation += 1
        state = .loading
        wentUnanswered = false
        await repository.close()
    }

    private func fetch(generation mine: Int) async {
        guard !stopped, mine == generation else { return }
        do {
            let answer = try await repository.read()
            guard !stopped, mine == generation else { return }
            show(answer)
            wentUnanswered = false
        } catch is CancellationError {
            return
        } catch {
            guard !stopped, mine == generation else { return }
            let failure = (error as? Backend.Failure)?.flowFailure ?? .unknown
            wentUnanswered = failure.kind == .unreachable
            if failure.isOffline {
                state = .offline(state.read)
            } else if let kept = state.read {
                state = .content(kept)
            } else if state != .empty {
                state = .failed(failure)
            }
        }
    }

    private func show(_ answer: Backend.Goals.ReadOut) {
        if let read = answer.read, !read.lines.isEmpty {
            state = .content(Flows.GoalsRead(read))
        } else {
            state = .empty
        }
    }
}
