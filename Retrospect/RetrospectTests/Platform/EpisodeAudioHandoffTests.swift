import Foundation
@testable import Retrospect
import Testing

/// Podcasts data that answers from a script, in order, and counts what it was asked.
@MainActor @Observable
private final class Scripted: Flows.PodcastsData {
    var state: Flows.Podcasts.LibraryState = .loading
    private var answers: [Result<Flows.Podcasts.Episode, Flows.Failure>]
    private(set) var asked = 0

    init(_ answers: [Result<Flows.Podcasts.Episode, Flows.Failure>]) {
        self.answers = answers
    }

    func library() async -> Flows.Podcasts.LibraryState { state }
    func refresh() async {}
    func episode(id _: String) async -> Result<Flows.Podcasts.Episode, Flows.Failure> {
        asked += 1
        return answers.isEmpty ? .failure(Flows.Failure(.server)) : answers.removeFirst()
    }
}

/// P.load-audio (change 11, F113/B7): the episode the sheet fetched is handed to the player, so opening an episode
/// asks the server once. When there is no audio, the reason is known (and logged by the player), never just
/// "couldn't load".
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct EpisodeAudioHandoffTests {
    /// Nothing is ever sent: an episode's audio never needs the journal's client.
    private struct NoSending: Backend.Sending {
        func send<E: Backend.Endpoint>(_: E) async throws -> E.Response { throw Backend.Failure(.internal) }
    }

    /// What the source's download does, per call, and which addresses it was asked for.
    private final class Downloads: @unchecked Sendable {
        enum Outcome { case audio, empty, refused, dropped }

        private let lock = NSLock()
        private var script: [Outcome]
        private(set) var urls: [URL] = []

        init(_ script: [Outcome]) {
            self.script = script
        }

        func next(_ url: URL) throws -> URL {
            let outcome: Outcome = lock.withLock {
                urls.append(url)
                return script.isEmpty ? .audio : script.removeFirst()
            }
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            switch outcome {
            case .audio: try Data("audio".utf8).write(to: file)
            case .empty: try Data().write(to: file)
            case .refused: throw Platform.Media.Source.Failure.unavailable(.downloadRefused)
            case .dropped: throw URLError(.networkConnectionLost)
            }
            return file
        }
    }

    private static let at = Date(timeIntervalSince1970: 1_792_569_604)
    private let directory = FileManager.default.temporaryDirectory.appendingPathComponent("handoff-\(UUID().uuidString)", isDirectory: true)

    private func source(_ downloads: Downloads) -> Platform.Media.Source {
        Platform.Media.Source(
            directory: directory, now: { Self.at }, isOnline: { true }, download: { try downloads.next($0) }, refetch: { nil }
        )
    }

    private func file(_ item: Flows.PlaybackItem, _ podcasts: Scripted, _ source: Platform.Media.Source) async throws -> URL {
        let repository = try Platform.Repositories.Journal(database: Store.LocalDatabase.inMemory(ownerUserID: "user-a"), client: NoSending())
        return try await Platform.PersonStack.audioFile(for: item, rate: 1, repository: repository, source: source, podcasts: podcasts)
    }

    /// The fixture episode with its audio link (good for an hour from `at`), or without one.
    private func episode(audio: Bool = true) throws -> Flows.Podcasts.Episode {
        let whole = try EpisodePlayableTests.episode("episode.v2")
        guard !audio else { return whole }
        return Flows.Podcasts.Episode(
            id: whole.id, kind: whole.kind, number: whole.number, title: whole.title, about: whole.about, durationSeconds: whole.durationSeconds,
            timing: whole.timing, createdAt: whole.createdAt, coversFrom: whole.coversFrom, coversTo: whole.coversTo, hasAudio: false,
            madeFrom: whole.madeFrom, chapters: whole.chapters, lines: whole.lines, description: whole.description, claims: whole.claims,
            audio: nil, feedback: whole.feedback
        )
    }

    @Test("the item made from a fetched episode carries its audio link")
    func theItemCarriesTheLink() throws {
        let fetched = try episode()
        #expect(fetched.playbackItem.audio == fetched.audio)
        #expect(fetched.playbackItem.audio != nil)
        #expect(try episode(audio: false).playbackItem.audio == nil)
    }

    @Test("a second request that would fail is never made: the player downloads from the episode it was handed")
    func aFailedSecondRequestDoesNotMatter() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let fetched = try episode()
        // the sheet's own request already happened; anything asked now is the second request, and it fails
        let podcasts = Scripted([.failure(Flows.Failure(.server))])
        let downloads = Downloads([.audio])

        let file = try await file(fetched.playbackItem, podcasts, source(downloads))

        #expect(file.lastPathComponent == "\(fetched.id).mp3")
        #expect(podcasts.asked == 0)
        #expect(try downloads.urls == [#require(fetched.audio).url])
    }

    @Test("missing audio: an episode that answers without a link is unavailable because it has no audio link")
    func missingAudio() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let silent = try episode(audio: false)
        let podcasts = Scripted([.success(silent)])
        let downloads = Downloads([])

        await #expect(throws: Platform.Media.Source.Failure.unavailable(.noAudioLink)) {
            try await file(silent.playbackItem, podcasts, source(downloads))
        }
        // nothing was handed, so the player took its one look; nothing was downloaded
        #expect(podcasts.asked == 1)
        #expect(downloads.urls.isEmpty)
    }

    @Test("a failed download: the handed link is refused, one fresh look gets a new link, and that plays")
    func aRefusedDownloadGetsOneFreshLook() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let fetched = try episode()
        let podcasts = Scripted([.success(fetched)])
        let downloads = Downloads([.refused, .audio])

        let file = try await file(fetched.playbackItem, podcasts, source(downloads))

        #expect(file.lastPathComponent == "\(fetched.id).mp3")
        #expect(podcasts.asked == 1)
        #expect(downloads.urls.count == 2)
    }

    @Test("a failed download that stays failed says which way it failed: refused, dropped, or empty")
    func aFailedDownloadSaysWhy() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let fetched = try episode()
        let cases: [(Downloads.Outcome, Platform.Media.Trouble)] = [
            (.refused, .downloadRefused), (.dropped, .downloadFailed), (.empty, .downloadEmpty),
        ]
        for (outcome, reason) in cases {
            let podcasts = Scripted([.success(fetched)])
            let downloads = Downloads([outcome, outcome])
            await #expect(throws: Platform.Media.Source.Failure.unavailable(reason)) {
                try await file(fetched.playbackItem, podcasts, source(downloads))
            }
            #expect(podcasts.asked == 1)
            #expect(downloads.urls.count == 2)
        }
    }

    @Test("a failed download and a failed second request: unavailable for the download's reason, after exactly one more look")
    func aFailedDownloadThenAFailedSecondRequest() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let fetched = try episode()
        let podcasts = Scripted([.failure(Flows.Failure(.server))])
        let downloads = Downloads([.refused])

        await #expect(throws: Platform.Media.Source.Failure.unavailable(.downloadRefused)) {
            try await file(fetched.playbackItem, podcasts, source(downloads))
        }
        #expect(podcasts.asked == 1)
        #expect(downloads.urls.count == 1)
    }

    @Test("an item made without its episode (a failed open) and a request that fails again: not fetched; offline stays offline")
    func aFailedOpenThenAFailedRequest() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let bare = Flows.PlaybackItem(id: "ep", kind: .episode, title: "the week", parts: [], durationSeconds: nil)
        let refused = Scripted([.failure(Flows.Failure(.server))])
        await #expect(throws: Platform.Media.Source.Failure.unavailable(.notFetched)) {
            try await file(bare, refused, source(Downloads([])))
        }
        let offline = Scripted([.failure(Flows.Failure(.network))])
        await #expect(throws: Platform.Media.Source.Failure.offline) {
            try await file(bare, offline, source(Downloads([])))
        }
        let silent = Scripted([.failure(.unreachable)])
        await #expect(throws: Platform.Media.Source.Failure.unavailable(.notFetched)) {
            try await file(bare, silent, source(Downloads([])))
        }
        let signedOut = Scripted([.failure(.signedOut)])
        await #expect(throws: CancellationError.self) {
            try await file(bare, signedOut, source(Downloads([])))
        }
    }

    @Test("a non-2xx download answer is refused (4xx: the link ran out or the file is missing) or failed (anything else)")
    func refusals() throws {
        let url = try #require(URL(string: "https://example.test/e.mp3"))
        func answer(_ status: Int) throws -> URLResponse {
            try #require(HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil))
        }
        #expect(try Platform.Media.Source.refusal(answer(403)) == .downloadRefused)
        #expect(try Platform.Media.Source.refusal(answer(404)) == .downloadRefused)
        #expect(try Platform.Media.Source.refusal(answer(400)) == .downloadRefused)
        #expect(try Platform.Media.Source.refusal(answer(503)) == .downloadFailed)
        #expect(Platform.Media.Source.refusal(URLResponse(url: url, mimeType: nil, expectedContentLength: 0, textEncodingName: nil)) == .downloadFailed)
    }
}
