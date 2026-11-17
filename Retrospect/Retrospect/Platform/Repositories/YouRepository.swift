import Foundation

extension Platform.Repositories {
    protocol YouReading: Sendable {
        func search(_ body: Backend.You.Search.Body) async throws -> Backend.You.Search
        func found(_ body: Backend.You.Search.Body) async throws -> Backend.You.Found
        func close() async
        func lastAtRest() async -> Flows.YouAtRest?
        func lastUnderstanding() async -> Backend.You.Understanding?
        func lastNode(_ ref: Flows.NodeRef) async -> Backend.You.Node?
        func lastSource(kind: String, id: String) async -> Backend.You.Source?
        func atRest() async throws -> Flows.YouAtRest
        func understanding() async throws -> Backend.You.Understanding
        func node(_ ref: Flows.NodeRef) async throws -> Backend.You.Node
        func source(kind: String, id: String) async throws -> Backend.You.Source
    }

    /// One person's network reads. Nothing is written to disk. Closing wins over every late response.
    actor You: YouReading {
        private let client: any Backend.Sending
        private var closed = false
        private var sent = 0
        private var keptFrom: [String: Int] = [:]
        private var keptPortrait: Backend.You.Portrait?
        private var keptUnderstanding: Backend.You.Understanding?
        private var keptRest: Flows.YouAtRest?
        private var nodes: [Flows.NodeRef: Backend.You.Node] = [:]
        private var sources: [Flows.NodeRef: Backend.You.Source] = [:]

        init(client: any Backend.Sending) { self.client = client }

        func close() {
            closed = true
            keptPortrait = nil
            keptUnderstanding = nil
            keptRest = nil
            nodes = [:]
            sources = [:]
            keptFrom = [:]
        }

        func lastPortrait() -> Backend.You.Portrait? { keptPortrait }
        func lastUnderstanding() -> Backend.You.Understanding? { keptUnderstanding }
        func lastAtRest() -> Flows.YouAtRest? { keptRest }
        func lastNode(_ ref: Flows.NodeRef) -> Backend.You.Node? { nodes[ref] }
        func lastSource(kind: String, id: String) -> Backend.You.Source? { sources[.init(kind: kind, id: id)] }

        private func begin() throws -> Int {
            guard !closed, !Task.isCancelled else { throw CancellationError() }
            sent += 1
            return sent
        }

        private func accepts(_ request: Int, for key: String) throws -> Bool {
            guard !closed, !Task.isCancelled else { throw CancellationError() }
            guard request > (keptFrom[key] ?? 0) else { return false }
            keptFrom[key] = request
            return true
        }

        func search(_ body: Backend.You.Search.Body) async throws -> Backend.You.Search {
            _ = try begin()
            let value = try await client.send(Backend.Endpoints.SearchYou(body: body, key: body.clientSearchId)).search
            guard !closed, !Task.isCancelled else { throw CancellationError() }
            return value
        }

        func found(_ body: Backend.You.Search.Body) async throws -> Backend.You.Found {
            _ = try begin()
            let value = try await client.send(Backend.Endpoints.SearchSourcesYou(body: body)).found
            guard !closed, !Task.isCancelled else { throw CancellationError() }
            return value
        }

        func portrait() async throws -> Backend.You.Portrait {
            let request = try begin()
            let value = try await client.send(Backend.Endpoints.Portrait()).portrait
            if try accepts(request, for: "portrait") {
                keptPortrait = value
            }
            return value
        }

        func atRest() async throws -> Flows.YouAtRest {
            let request = try begin()
            // A7: the portrait and the sources are asked for side by side (they were one after the other)
            async let portrayed = portrait()
            async let listed = client.send(Backend.Endpoints.SourcesList())
            _ = try await portrayed
            guard !closed, !Task.isCancelled else { throw CancellationError() }
            let list = try await listed.sources
            let value = Flows.YouAtRest(questionAbout: nil, sources: Flows.YouWords.sources(list))
            if try accepts(request, for: "rest") {
                keptRest = value
            }
            return value
        }

        func understanding() async throws -> Backend.You.Understanding {
            let request = try begin()
            let value = try await client.send(Backend.Endpoints.Understanding()).understanding
            if try accepts(request, for: "understanding") {
                keptUnderstanding = value
            }
            return value
        }

        func node(_ ref: Flows.NodeRef) async throws -> Backend.You.Node {
            let request = try begin()
            let value = try await client.send(Backend.Endpoints.NodeByID(kind: ref.kind, id: ref.id)).node
            if try accepts(request, for: "node:" + ref.kind + ":" + ref.id) {
                nodes[ref] = value
            }
            return value
        }

        func source(kind: String, id: String) async throws -> Backend.You.Source {
            let request = try begin()
            let value = try await client.send(Backend.Endpoints.SourceByID(kind: kind, id: id)).source
            if try accepts(request, for: "source:" + kind + ":" + id) {
                sources[.init(kind: kind, id: id)] = value
            }
            return value
        }
    }
}

/// Held repositories in tests need no cache.
extension Platform.Repositories.YouReading {
    /// A repository with no fast list: the page then says only what stage it is at.
    func found(_: Backend.You.Search.Body) async throws -> Backend.You.Found { throw CancellationError() }
    func lastAtRest() async -> Flows.YouAtRest? { nil }
    func lastUnderstanding() async -> Backend.You.Understanding? { nil }
    func lastNode(_: Flows.NodeRef) async -> Backend.You.Node? { nil }
    func lastSource(kind _: String, id _: String) async -> Backend.You.Source? { nil }
}

extension Platform.Repositories.You {
    /// The node as the person has said it: "still true" is `confirmed`, "not right" is gone (with its own line). Pure.
    static func merging(_ state: Flows.YouState<Flows.Node>, verdict: Flows.NodeAnswer?) -> Flows.YouState<Flows.Node> {
        switch verdict {
        case nil:
            return state
        case .notRight:
            return .failed(.saidNotRight)
        case .stillTrue:
            switch state {
            case let .content(node): return .content(node.confirming)
            case let .offline(node?): return .offline(node.confirming)
            default: return state
            }
        }
    }

    /// The node after the person's newest word has reached the door. A delivered "not right" turns the server's
    /// `not_found` (and an offline kept copy) into its own line; a delivered "still true" confirms an offline kept copy
    /// (read before the door heard it), as a queued one does; fresh server content and every other word stand. Pure.
    static func delivered(_ state: Flows.YouState<Flows.Node>, verdict: Flows.NodeAnswer?) -> Flows.YouState<Flows.Node> {
        if verdict == .stillTrue, case let .offline(node?) = state {
            return .offline(node.confirming)
        }
        guard verdict == .notRight else { return state }
        switch state {
        case let .failed(failure) where failure.kind == .notFound: return .failed(.saidNotRight)
        case .offline: return .failed(.saidNotRight)
        default: return state
        }
    }
}
