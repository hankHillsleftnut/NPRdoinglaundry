import Foundation
import Observation
@testable import Retrospect
import Testing

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct SystemAccountSignInTests {
    @MainActor @Observable
    final class Session: AccountSignInSession {
        var starts = 0
        var cancels = 0
        var startsSuccessfully = true
        var completion: (@Sendable (AccountSignInResult) -> Void)?

        func start() -> Bool {
            starts += 1
            return startsSuccessfully
        }

        func cancel() { cancels += 1 }
    }

    private let url = URL(string: "https://accounts.google.com/authorize")!

    @MainActor @Observable
    final class CreatedSession {
        var value: Session?
    }

    @Test("cancellation closes the system session without waiting for its completion")
    func cancellationClosesSession() async {
        let session = Session()
        let signIn = SystemAccountSignIn { _, completion in
            session.completion = completion
            return session
        }
        let pending = Task { await signIn.run(url: url) }
        await observedUntil { session.starts == 1 }
        pending.cancel()
        #expect(await pending.value == .cancelled)
        #expect(session.cancels == 1)
        // ASWebAuthenticationSession may still deliver a callback after cancel().
        session.completion?(.finished(provider: "google", status: "syncing"))
        await Task.yield()
        #expect(session.cancels == 1)
    }

    @Test("a run cancelled before entry never starts a browser session")
    func cancelledBeforeEntry() async {
        let session = Session()
        let signIn = SystemAccountSignIn { _, _ in session }
        let pending = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await signIn.run(url: url)
        }
        #expect(await pending.value == .cancelled)
        #expect(session.starts == 0 && session.cancels == 0)
    }

    @Test("a second direct run cannot replace a pending browser session")
    func pendingSessionIsNotReplaced() async {
        let session = Session()
        let signIn = SystemAccountSignIn { _, completion in
            session.completion = completion
            return session
        }
        let first = Task { await signIn.run(url: url) }
        await observedUntil { session.starts == 1 }
        #expect(await signIn.run(url: url) == .failed)
        #expect(session.starts == 1)
        first.cancel()
        #expect(await first.value == .cancelled)
        #expect(session.cancels == 1)
    }

    @Test("completed and refused sessions are released, and stale completions cannot finish a new run")
    func completionReleasesSession() async {
        let created = CreatedSession()
        weak var previous: Session?
        let signIn = SystemAccountSignIn { _, completion in
            let session = Session()
            session.completion = completion
            created.value = session
            return session
        }
        let first = Task { await signIn.run(url: url) }
        await observedUntil { created.value?.starts == 1 }
        let stale = created.value?.completion
        previous = created.value
        created.value?.completion?(.finished(provider: "google", status: "syncing"))
        #expect(await first.value == .finished(provider: "google", status: "syncing"))
        created.value = nil
        #expect(previous == nil)

        let second = Task { await signIn.run(url: url) }
        await observedUntil { created.value?.starts == 1 }
        stale?(.failed)
        created.value?.completion?(.cancelled)
        #expect(await second.value == .cancelled)
        previous = created.value
        created.value = nil
        #expect(previous == nil)

        let refused = Session()
        refused.startsSuccessfully = false
        let refusing = SystemAccountSignIn { _, completion in
            refused.completion = completion
            return refused
        }
        #expect(await refusing.run(url: url) == .failed)
        refused.completion?(.cancelled)
        await Task.yield()
    }

    @Test("stop cancels the real sign-in adapter's session and clears the live seam")
    func stopClosesSystemSheet() async {
        let backend = ScriptedBackend()
        let session = Session()
        let signIn = SystemAccountSignIn { _, completion in
            session.completion = completion
            return session
        }
        let data = LiveConnectData(client: backend, signIn: signIn, reachability: ManualReachability())
        backend.script(Backend.Endpoints.GetSources.self, [.success(.init(sources: [
            .init(id: "google_docs", name: "docs", place: .account, status: .notConnected),
        ]))])
        backend.script(Backend.Endpoints.ConnectSourceStart.self, [.success(.init(mode: .browser, authorizationUrl: url))])
        await data.refresh()
        let pending = Task { await data.connect("google_docs") }
        await observedUntil { session.starts == 1 }
        data.stop()
        #expect(await pending.value == .notConnected)
        #expect(session.cancels == 1)
        #expect(data.sources.isEmpty && data.lastFailure == nil)
        #expect(backend.sent(Backend.Endpoints.GetSources.self).count == 1)
    }
}
