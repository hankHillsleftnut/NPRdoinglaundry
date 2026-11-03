import Foundation
@testable import Retrospect
import Testing

/// PC.live.data: the podcasts data is built per person inside `PersonStack` (a registered group) and torn down
/// with it, before the outbox stops and before the player unloads. Fixtures 03 through a real client on a stubbed
/// session.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct PersonStackPodcastsTests {
    private typealias Stack = Platform.PersonStack

    private struct Tokens: Backend.TokenProviding {
        func accessToken() async throws -> String { "token" }
        func refreshAfterUnauthorized(failedToken _: String) async throws -> String { "token" }
    }

    /// Copy of PersonStackTests' sender: keeps a send open until released, ignoring cancellation.
    private final class HeldSender: Store.OutboxSending, @unchecked Sendable {
        private let lock = NSLock()
        private var released = false
        private var waiters: [CheckedContinuation<Void, Never>] = []

        var held: Int {
            lock.withLock { waiters.count }
        }

        func release() {
            let resumed: [CheckedContinuation<Void, Never>] = lock.withLock {
                released = true
                defer { waiters = [] }
                return waiters
            }
            resumed.forEach { $0.resume() }
        }

        func send(_ item: Store.OutboxRow) async throws -> Store.OutboxSendResult {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                let open: Bool = lock.withLock {
                    if released {
                        return true
                    }
                    waiters.append(continuation)
                    return false
                }
                if open {
                    continuation.resume()
                }
            }
            return Store.OutboxSendResult(serverID: "server-\(item.id)", reading: .waiting)
        }
    }

    /// One person's world: a stubbed network, its reachability, and the stack opened on a fresh store.
    @MainActor
    private struct World {
        let session = URLSession.stubbed()
        let network = ManualReachability()
        let stack: Stack

        init(user: String, sender: (any Store.OutboxSending)? = nil) throws {
            let session = session
            let network = network
            let client = Backend.Client(
                configuration: .resolve(.local, info: ["CFBundleShortVersionString": "1.0", "CFBundleVersion": "42"], isRelease: false),
                session: session, tokens: Tokens(), reachability: network, clock: TestClock(), log: Platform.Log.Recorder()
            )
            let environment = Platform.AppEnvironment.preview()
            stack = try Stack.open(
                database: Store.LocalDatabase.inMemory(ownerUserID: user), userID: user,
                using: .init(client: client, session: environment.session, reachability: network, log: environment.log),
                sender: sender
            )
        }

        func serve(_ name: String) throws {
            let body = try Fixtures.data("03", name)
            StubProtocol.register(on: session) { request in (HTTPURLResponse.stub(request), body) }
        }

        func requests(to path: String) -> Int {
            StubProtocol.requests(on: session).filter { $0.url?.path == path }.count
        }
    }

    private static func settle(_ condition: @MainActor () -> Bool) async throws {
        for _ in 0 ..< 500 where !condition() {
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(condition(), "did not settle")
    }

    @Test("(a) the stack's podcasts data fetches the library once through the stack's client; an empty library is content")
    func libraryThroughTheStack() async throws {
        let world = try World(user: "user-a")
        try world.serve("podcasts.library")
        let state = await world.stack.podcastsData.library()
        let library = try #require(state.library)
        #expect(state == .content(library))
        #expect(world.requests(to: "/v2/podcasts") == 1)
        await world.stack.close()

        let empty = try World(user: "user-a")
        try empty.serve("podcasts.library.empty")
        let emptyState = await empty.stack.podcastsData.library()
        guard case .content = emptyState else {
            Issue.record("an empty library must be content, got \(emptyState)")
            return
        }
        await empty.stack.close()
    }

    @Test("(b) close stops the podcasts data before the outbox and before the player unloads")
    func closeOrder() async throws {
        let sender = HeldSender()
        let world = try World(user: "user-a", sender: sender)
        let stack = world.stack
        try world.serve("podcasts.library")
        #expect(await stack.podcastsData.library().library != nil)
        await stack.playback.load(Flows.PlaybackItem(id: "b1", kind: .brief, title: "today's brief", parts: [], durationSeconds: 60))
        try await stack.outbox.enqueueEntry(#require(Store.EntryDraft(kind: .typed, text: "private words", createdAt: Date())))
        try await Self.settle { sender.held > 0 }

        let closed = Platform.Box(false)
        let closing = Task { @MainActor in
            await stack.close()
            closed.value = true
        }
        for _ in 0 ..< 500 where await !stack.outbox.stopped {
            try await Task.sleep(for: .milliseconds(10))
        }
        try await Task.sleep(for: .milliseconds(50))

        #expect(closed.value == false, "close waits for the outbox's send")
        #expect(await stack.podcastsData.episode(id: "any") == .failure(.signedOut), "the group stopped before the outbox")
        #expect(stack.podcastsData.state == .loading)
        #expect(stack.playback.item?.id == "b1", "the player unloads after")
        let before = world.requests(to: "/v2/podcasts")
        await stack.podcastsData.refresh()
        #expect(await stack.podcastsData.library() == .loading)
        #expect(world.requests(to: "/v2/podcasts") == before, "no request after close")

        sender.release()
        await closing.value
        #expect(closed.value)
        #expect(stack.playback.item == nil)
    }

    @Test("(c) person A's late library answer never reaches person B")
    func crossPerson() async throws {
        let a = try World(user: "user-a")
        let release = DispatchSemaphore(value: 0)
        let body = try Fixtures.data("03", "podcasts.library")
        StubProtocol.register(on: a.session) { request in
            _ = release.wait(timeout: .now() + 20)
            return (HTTPURLResponse.stub(request), body)
        }
        let stackA = a.stack
        let loadA = Task { @MainActor in await stackA.podcastsData.library() }
        try await Self.settle { a.requests(to: "/v2/podcasts") == 1 }
        await stackA.close()

        let b = try World(user: "user-b")
        try b.serve("podcasts.library.empty")
        let stateB = await b.stack.podcastsData.library()
        guard case let .content(empty) = stateB else {
            Issue.record("B should hold the empty library, got \(stateB)")
            return
        }
        #expect(empty.items.isEmpty)

        release.signal()
        #expect(await loadA.value == .loading)
        #expect(stackA.podcastsData.state == .loading)
        #expect(b.stack.podcastsData.state == stateB)
        #expect(b.requests(to: "/v2/podcasts") == 1)
        await b.stack.close()
    }

    @Test("(d) offline: nothing to show on the first look; a kept library survives going offline")
    func offline() async throws {
        let world = try World(user: "user-a")
        world.network.set(online: false)
        StubProtocol.register(on: world.session) { _ in throw URLError(.notConnectedToInternet) }
        #expect(await world.stack.podcastsData.library() == .offline(nil))

        world.network.set(online: true)
        try world.serve("podcasts.library")
        let kept = try #require(await world.stack.podcastsData.library().library)
        world.network.set(online: false)
        StubProtocol.register(on: world.session) { _ in throw URLError(.notConnectedToInternet) }
        await world.stack.podcastsData.refresh()
        #expect(world.stack.podcastsData.state == .offline(kept))
        await world.stack.close()
    }

    @Test("(e) fence: only PersonStack+Podcasts.swift builds a LivePodcastsData in app code")
    func onlyTheGroupBuildsIt() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Retrospect", isDirectory: true)
        let walker = try #require(FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil))
        var scanned = 0
        var builders: [String] = []
        while let url = walker.nextObject() as? URL {
            guard url.pathExtension == "swift" else { continue }
            scanned += 1
            guard let text = try? String(contentsOf: url, encoding: .utf8), text.contains("LivePodcastsData(") else { continue }
            builders.append(url.lastPathComponent)
        }
        #expect(scanned > 100)
        #expect(builders.filter { $0 != "LivePodcastsData.swift" } == ["PersonStack+Podcasts.swift"], "builders: \(builders)")
    }
}
