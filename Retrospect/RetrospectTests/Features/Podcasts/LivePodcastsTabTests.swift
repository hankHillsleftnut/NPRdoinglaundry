import Foundation
import Observation
@testable import Retrospect
import Testing

private typealias Podcasts = Flows.Podcasts

/// PC.live.tab: the podcasts tab on the person's real library. The model is held per person, a tab never
/// stays blank in Release, and the live file carries no sample or debug type.
@MainActor
@Observable
private final class ScriptedPodcasts: Flows.PodcastsData {
    var state: Podcasts.LibraryState
    var wentUnanswered: Bool

    init(_ state: Podcasts.LibraryState, wentUnanswered: Bool = false) {
        self.state = state
        self.wentUnanswered = wentUnanswered
    }

    func library() async -> Podcasts.LibraryState { state }
    func refresh() async {}
    func episode(id _: String) async -> Result<Podcasts.Episode, Flows.Failure> { .failure(Flows.Failure(.network)) }
}

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct LivePodcastsTabTests {
    /// The hero in `podcasts.library`.
    private let heroID = "0b6f3a52-6c1e-4d0a-9b1e-2f7c0d4e9a01"

    private static func library() throws -> Podcasts.Library {
        let envelope = try #require(JSONSerialization.jsonObject(with: Fixtures.data("03", "podcasts.library")) as? [String: Any])
        let payload = try JSONSerialization.data(withJSONObject: #require(envelope["data"]))
        return try Backend.Coding.decoder.decode(Podcasts.Library.self, from: payload)
    }

    // (c) the model for the person

    @Test("a person's library gives a model on the content, with the fixture's lead (a brief, the newest item) on the big card")
    func modelShowsTheLibrary() throws {
        let data = try ScriptedPodcasts(.content(Self.library()))
        let model = try #require(LivePodcastsTab.Models().model(for: data))
        guard case let .content(content) = model.viewState else {
            Issue.record("expected content")
            return
        }
        // Founder, 5 Nov: the newest item leads; the fixture's newest is a voiced brief, and the hero episode is a square under "earlier"
        #expect(content.hero?.id == "9e4d7a20-1b3c-4e5f-8a6d-2c0b1f3e5d74" && content.hero?.art == .brief)
        #expect(content.earlier.contains { $0.id == heroID })
        #expect(!content.earlier.contains { $0.id == content.hero?.id })
    }

    @Test("the same stack twice is the same model; another stack is a new one; no data is no model")
    func oneModelPerStack() throws {
        let models = LivePodcastsTab.Models()
        let first = ScriptedPodcasts(.loading)
        let model = try #require(models.model(for: first))
        #expect(models.model(for: first) === model)
        let second = ScriptedPodcasts(.loading)
        #expect(try #require(models.model(for: second)) !== model)
        #expect(models.model(for: nil) == nil)
    }

    // A14 (perf audit, 16 Nov): coming back reads the library only while the tab is shown, at most once a minute

    @Test("A14: 5 returns to the app with the tab hidden read nothing (they read 5 times); showing the tab then reads once")
    func comingBackHiddenReadsNothing() throws {
        let model = try #require(LivePodcastsTab.Models().model(for: ScriptedPodcasts(.loading)))
        var time = Date(timeIntervalSince1970: 1_792_591_200)
        let looks = LivePodcastsTab.ComingBack(now: { time })
        var reads = 0
        for _ in 0 ..< 5 {
            looks.cameBack()
            reads += looks.due(shown: false, active: true, for: model) ? 1 : 0
            time += 5
        }
        #expect(reads == 0)
        // the return is remembered: the tab reads once when it is next shown, and not again for showing alone
        #expect(looks.due(shown: true, active: true, for: model))
        #expect(!looks.due(shown: true, active: true, for: model))
    }

    @Test("A14: 5 returns in a minute with the tab shown read once; a minute on the next return reads again; a failed read is owed")
    func comingBackShownReadsOnceAMinute() throws {
        let model = try #require(LivePodcastsTab.Models().model(for: ScriptedPodcasts(.loading)))
        var time = Date(timeIntervalSince1970: 1_792_591_200)
        let looks = LivePodcastsTab.ComingBack(now: { time })
        var reads = 0
        for _ in 0 ..< 5 {
            looks.cameBack()
            reads += looks.due(shown: true, active: true, for: model) ? 1 : 0
            time += 5
        }
        #expect(reads == 1)
        #expect(!looks.due(shown: true, active: false, for: model), "never while the app is not active")
        time += 60
        #expect(looks.due(shown: true, active: true, for: model), "the returns inside the minute are still owed a read")
        looks.failed()
        #expect(looks.owed && looks.due(shown: true, active: true, for: model))
    }

    @Test("DS-001: a read the server didn't answer is still owed, even with the library on the page")
    func anUnansweredReadIsStillOwed() throws {
        let data = try ScriptedPodcasts(.content(Self.library()))
        let model = try #require(LivePodcastsTab.Models().model(for: data))
        #expect(LivePodcastsTab.settled(model))
        data.wentUnanswered = true
        #expect(!LivePodcastsTab.settled(model))
        for state in [Podcasts.LibraryState.loading, .offline(nil), .failed(.unreachable)] {
            #expect(try !LivePodcastsTab.settled(#require(LivePodcastsTab.Models().model(for: ScriptedPodcasts(state)))))
        }
    }

    // (d) never a blank tab in Release

    @Test("every state the page cannot draw has a line in Release; the drawn ones have none")
    func releaseFallback() {
        #expect(PodcastsPage.releaseFallback(for: .empty) == .empty)
        #expect(PodcastsPage.releaseFallback(for: .failed) == .failed)
        #expect(PodcastsPage.releaseFallback(for: .offline(nil)) == .offline)
        #expect(PodcastsPage.releaseFallback(for: .loading) == .canvas)
        let content = PodcastsContent(hero: nil, earlier: [EpisodeSquare(id: "a", title: "t", meta: "m", art: .brief)])
        #expect(PodcastsPage.releaseFallback(for: .content(content)) == nil)
        #expect(PodcastsPage.releaseFallback(for: .offline(content)) == nil)
    }

    // (e) the fence

    @Test("the live file has no #if DEBUG, no sample type and none of the route table's names")
    func fence() throws {
        let url = ReleaseRouteTableTests.appRoot.appendingPathComponent("Features/Podcasts/LivePodcastsTab.swift")
        let text = try String(contentsOf: url, encoding: .utf8)
        let code = text.split(separator: "\n", omittingEmptySubsequences: false)
            .map { line in line.range(of: #"(^|\s)//"#, options: .regularExpression).map { String(line[..<$0.lowerBound]) } ?? String(line) }
            .joined(separator: "\n")
        #expect(!code.contains("#if DEBUG"))
        #expect(!code.contains("Sample"))
        #expect(!code.contains("Scenario"))
        for name in AppRouteTableTests.tableNames {
            #expect(code.range(of: #"\b"# + name + #"\b"#, options: .regularExpression) == nil, "names \(name)")
        }
    }
}
