import Foundation
@testable import Retrospect

/// Per-session scripted contract responses. Filled paths and parameters stay in tests, never in logs.
final class FixtureServer: @unchecked Sendable {
    enum Step: Sendable {
        case fixture(String, status: Int = 200)
        case status(Int, fixture: String? = nil, retryAfter: Int? = nil)
        case bytes(Data)
        case urlError(URLError.Code)
    }

    struct Request: Sendable {
        let method: Backend.Method
        let template: Backend.PathTemplate?
        let path: String
        let parameters: [String: String]
        let query: [URLQueryItem]
        let headers: [String: String]
        let bodyKeys: Set<String>

        func header(_ name: String) -> String? {
            headers.first { $0.key.caseInsensitiveCompare(name) == .orderedSame }?.value
        }
    }

    struct Tokens: Backend.TokenProviding {
        func accessToken() async throws -> String { "fixture-access" }
        func refreshAfterUnauthorized(failedToken _: String) async throws -> String { "fixture-refreshed" }
    }

    private struct Route: Hashable {
        let method: Backend.Method
        let path: Backend.PathTemplate
    }

    let session: URLSession
    private let lock = NSLock()
    private var scripts: [Route: [Step]] = [:]
    private var recorded: [Request] = []

    init() {
        session = .stubbed()
        StubProtocol.register(on: session) { [weak self] request in
            guard let self else { throw StubProtocol.Failure.unstubbedSession }
            return try respond(to: request)
        }
    }

    deinit {
        StubProtocol.clear(session)
        session.invalidateAndCancel()
    }

    func script(_ method: Backend.Method, _ path: Backend.PathTemplate, _ steps: [Step]) {
        lock.withLock { scripts[Route(method: method, path: path)] = steps }
    }

    var requests: [Request] {
        lock.withLock { recorded }
    }

    func requests(for method: Backend.Method, _ path: Backend.PathTemplate) -> [Request] {
        requests.filter { $0.method == method && $0.template == path }
    }

    func client(
        tokens: any Backend.TokenProviding = Tokens(),
        reachability: any Backend.Reachability = ManualReachability(),
        clock: any Clock<Duration> = ContinuousClock(),
        log: any Platform.LogSink = Platform.Log.Recorder()
    ) -> Backend.Client {
        Backend.Client(
            configuration: .resolve(.local, info: [:]), session: session, tokens: tokens,
            reachability: reachability, clock: clock, jitter: { _ in .zero }, log: log
        )
    }

    private func respond(to request: URLRequest) throws -> (HTTPURLResponse, Data) {
        let path = request.url?.path ?? ""
        let method = Backend.Method(rawValue: request.httpMethod ?? "GET") ?? .get
        let match = Backend.PathTemplate.allCases.compactMap { template -> (Backend.PathTemplate, [String: String])? in
            Self.parameters(template: template.rawValue, path: path).map { (template, $0) }
        }.first
        let object = request.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        let record = Request(
            method: method, template: match?.0, path: path, parameters: match?.1 ?? [:],
            query: request.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false)?.queryItems } ?? [],
            headers: request.allHTTPHeaderFields ?? [:], bodyKeys: Set(object?.keys.map { $0 } ?? [])
        )
        let step = lock.withLock { () -> Step? in
            recorded.append(record)
            guard let template = match?.0 else { return nil }
            let route = Route(method: method, path: template)
            guard var queue = scripts[route], !queue.isEmpty else { return nil }
            let next = queue.removeFirst()
            scripts[route] = queue
            return next
        }
        guard let step else {
            throw StubProtocol.Failure.noStub(method: method.rawValue, url: match?.0.rawValue ?? path)
        }
        switch step {
        case let .fixture(name, status):
            return try (HTTPURLResponse.stub(request, status: status), Self.fixture(name))
        case let .status(status, fixture, retryAfter):
            var headers = ["Content-Type": "application/json"]
            if let retryAfter {
                headers["Retry-After"] = String(retryAfter)
            }
            return try (HTTPURLResponse.stub(request, status: status, headers: headers), fixture.map(Self.fixture) ?? Data())
        case let .bytes(data):
            return (HTTPURLResponse.stub(request), data)
        case let .urlError(code):
            throw URLError(code)
        }
    }

    private static func fixture(_ name: String) throws -> Data {
        let parts = name.split(separator: "/", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { throw Fixtures.Missing(path: name) }
        return try Fixtures.data(parts[0], parts[1])
    }

    private static func parameters(template: String, path: String) -> [String: String]? {
        let pattern = template.split(separator: "/")
        let segments = path.split(separator: "/")
        guard pattern.count == segments.count else { return nil }
        var parameters: [String: String] = [:]
        for (expected, actual) in zip(pattern, segments) {
            if expected.hasPrefix(":") {
                parameters[String(expected.dropFirst())] = String(actual)
            } else if expected != actual {
                return nil
            }
        }
        return parameters
    }
}
