import Foundation
@testable import Retrospect
import Testing

/// B.signin-retry (change 24): the wake call sent as a sign-in sheet opens, and waiting for it.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct ServerWakeTests {
    /// A wake call the test answers by hand.
    private final class HeldPing: @unchecked Sendable {
        private let lock = NSLock()
        private var waiting: [CheckedContinuation<Backend.HealthPing.Answer, Never>] = []
        private var count = 0

        var calls: Int {
            lock.withLock { count }
        }

        func call() async -> Backend.HealthPing.Answer {
            await withCheckedContinuation { continuation in
                lock.withLock {
                    count += 1
                    waiting.append(continuation)
                }
            }
        }

        func answer(status: Int = 200, ms: Int = 42000) {
            let next = lock.withLock { waiting.isEmpty ? nil : waiting.removeFirst() }
            next?.resume(returning: Backend.HealthPing.Answer(status: status, ms: ms))
        }
    }

    private let recorder = Platform.Log.Recorder()

    private func settle(_ condition: () -> Bool) async {
        for _ in 0 ..< 500 where !condition() {
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(2))
        }
    }

    @Test("start sends one wake call; a second start while it is out sends none; once it answers the next start sends again")
    func oneCallAtATime() async {
        let ping = HeldPing()
        let wake = Session.ServerWake(ping: { await ping.call() }, log: recorder)

        wake.start()
        wake.start()
        await settle { ping.calls == 1 }
        #expect(ping.calls == 1)
        #expect(wake.isRunning)

        ping.answer()
        await settle { !wake.isRunning }
        #expect(!wake.isRunning)
        #expect(recorder.events == [.serverWoken(status: 200, ms: 42000)])

        wake.start()
        await settle { ping.calls == 2 }
        #expect(ping.calls == 2)
        ping.answer()
        await settle { !wake.isRunning }
    }

    @Test("settled returns at once when no wake call is out")
    func settledWithNothingOut() async {
        let wake = Session.ServerWake(ping: { Backend.HealthPing.Answer(status: 200, ms: 1) }, log: recorder, pause: { _ in
            Issue.record("nothing to wait for, so the limit is never started")
        })

        await wake.settled(within: .seconds(25))
    }

    @Test("settled waits for the wake call that is out, and returns when it answers")
    func settledWaitsForTheAnswer() async {
        let ping = HeldPing()
        // the limit never passes in this test: only the answer can let the waiter go
        let wake = Session.ServerWake(ping: { await ping.call() }, log: recorder, pause: { _ in try? await Task.sleep(for: .seconds(3600)) })
        wake.start()
        await settle { ping.calls == 1 }
        let done = Platform.Box(false)

        let waiter = Task {
            await wake.settled(within: .seconds(25))
            done.value = true
        }
        try? await Task.sleep(for: .milliseconds(30))
        #expect(!done.value, "still waiting while the wake call is out")

        ping.answer()
        await waiter.value
        #expect(done.value)
    }

    @Test("a wake call that never answers holds the sign-in only up to the limit")
    func settledGivesUpAtTheLimit() async {
        let ping = HeldPing()
        let limits = Platform.Box([Duration]())
        let wake = Session.ServerWake(ping: { await ping.call() }, log: recorder, pause: { limits.value.append($0) })
        wake.start()
        await settle { ping.calls == 1 }

        await wake.settled(within: .seconds(25))

        #expect(limits.value == [.seconds(25)])
        #expect(wake.isRunning, "the call itself is left to finish")
        ping.answer()
        await settle { !wake.isRunning }
    }

    @Test("a wake call that fails (status 0) lets the sign-in go ahead, and is logged as it was")
    func aFailedWakeStillSettles() async {
        let ping = HeldPing()
        let wake = Session.ServerWake(ping: { await ping.call() }, log: recorder, pause: { _ in try? await Task.sleep(for: .seconds(3600)) })
        wake.start()
        await settle { ping.calls == 1 }

        let waiter = Task { await wake.settled(within: .seconds(25)) }
        ping.answer(status: 0, ms: 12)
        await waiter.value

        #expect(recorder.events == [.serverWoken(status: 0, ms: 12)])
    }

    @Test("the live call is a GET of /health on the app's server, and reads nothing but the status")
    func theLiveCall() async throws {
        let session = URLSession.stubbed()
        defer { StubProtocol.clear(session) }
        StubProtocol.register(on: session) { (HTTPURLResponse.stub($0, status: 200), Data(#"{"status":"ok"}"#.utf8)) }
        let call = try Backend.HealthPing.live(baseURL: #require(URL(string: "https://example.invalid")), session: session)

        let answer = await call()

        #expect(answer.status == 200)
        let sent = try #require(StubProtocol.requests(on: session).first)
        #expect(sent.url?.absoluteString == "https://example.invalid/health")
        #expect(sent.httpMethod == "GET")
        #expect(sent.value(forHTTPHeaderField: "Authorization") == nil)
        #expect(sent.httpBody == nil)

        StubProtocol.register(on: session) { _ in throw URLError(.timedOut) }
        #expect(await call().status == 0)
    }
}
