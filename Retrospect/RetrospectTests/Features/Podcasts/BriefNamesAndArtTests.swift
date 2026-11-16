import Foundation
@testable import Retrospect
import Testing

/// P.brief-art (change 15, F104): a brief is named by its day as of the moment you look, and each brief
/// wears its own art, made on the phone from its topic and date.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct BriefNamesAndArtTests {
    private static let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .gmt
        return calendar
    }()

    private static func brief(_ date: String, title: String = "three things moved since yesterday") -> Backend.Podcasts.BriefSummary {
        .init(id: "brief-\(date)", date: date, title: title, durationSeconds: 240, hasAudio: true)
    }

    private static func library(lead: Backend.Podcasts.BriefSummary, items: [Backend.Podcasts.BriefSummary] = []) -> Flows.Podcasts.Library {
        Flows.Podcasts.Library(hero: nil, lead: .brief(lead), upcoming: .nothing, items: items.map { .brief($0) }, nextCursor: nil)
    }

    /// A library that answers what it's given; the clock is moved by the test.
    @MainActor @Observable
    final class FixedLibrary: Flows.PodcastsData {
        var state: Flows.Podcasts.LibraryState

        init(_ library: Flows.Podcasts.Library) {
            state = .content(library)
        }

        func library() async -> Flows.Podcasts.LibraryState { state }
        func refresh() async {}
        func episode(id _: String) async -> Result<Flows.Podcasts.Episode, Flows.Failure> { .failure(Flows.Failure(.network)) }
    }

    @Test("F104: the app stays open past midnight; yesterday's brief stops saying today's")
    func namesFollowTheDayYouLook() async throws {
        var now = SamplePodcastsData.now // tue 21 oct, 9:41
        let data = FixedLibrary(Self.library(lead: Self.brief("2025-10-22"), items: [Self.brief("2025-10-21")]))
        let model = PodcastsModel(data: data, calendar: Self.utc) { now }
        await model.load()
        guard case let .content(before) = model.viewState else { Issue.record("expected content"); return }
        #expect(before.earlier.first?.title == "today's brief")

        now = try #require(Self.utc.date(byAdding: .day, value: 1, to: now)) // wed 22 oct: the app was never closed
        await model.retry() // what the tab does when the app comes back to the front
        guard case let .content(after) = model.viewState else { Issue.record("expected content"); return }
        #expect(after.hero?.title == "today's brief")
        #expect(after.earlier.first?.title == "tuesday's brief")
    }

    @Test("F104: the time zone changes with the app open (a flight); the same instant is worded in the new zone")
    func namesFollowTheZoneYouAreIn() async throws {
        let now = SamplePodcastsData.now // tue 21 oct, 9:41 UTC: still mon 20 oct, 23:41 in Honolulu
        var zone = Self.utc.timeZone
        let data = FixedLibrary(Self.library(lead: Self.brief("2025-10-20"), items: [Self.brief("2025-10-19")]))
        let model = PodcastsModel(data: data, calendar: Self.utc, clock: { now }, zone: { zone })
        await model.load()
        guard case let .content(before) = model.viewState else { Issue.record("expected content"); return }
        #expect(before.hero?.title == "monday's brief")
        #expect(before.hero?.label == "mon 20 oct · 4 min")

        zone = try #require(TimeZone(identifier: "Pacific/Honolulu")) // the instant has not moved
        model.rewordForToday() // what the tab does on a significant time change
        guard case let .content(after) = model.viewState else { Issue.record("expected content"); return }
        #expect(after.hero?.title == "today's brief")
        #expect(after.hero?.label == "today · 4 min")
        // parsed and printed in the same (new) zone: the day before is not one off
        #expect(after.earlier.first?.title == "sunday's brief")
        #expect(after.earlier.first?.meta == "sun 19 oct · 4 min")
    }

    @Test("a calendar given without a zone source keeps its zone (the tests' fixed UTC)")
    func aGivenCalendarKeepsItsZone() async {
        let now = SamplePodcastsData.now
        let data = FixedLibrary(Self.library(lead: Self.brief("2025-10-21")))
        let model = PodcastsModel(data: data, calendar: Self.utc) { now }
        await model.retry()
        guard case let .content(content) = model.viewState else { Issue.record("expected content"); return }
        #expect(content.hero?.title == "today's brief")
    }

    @Test("a brief older than a week is named by its date, never a weekday that means two days")
    func oldBriefsByDate() throws {
        let words = SamplePodcastsData.words // tue 21 oct
        let date = try #require(EpisodeWords.isoDay("2025-10-14", calendar: words.calendar))
        #expect(words.briefTitle(date) == "brief · tue 14 oct")
        let monday = try #require(EpisodeWords.isoDay("2025-10-20", calendar: words.calendar))
        #expect(words.briefTitle(monday) == "monday's brief")
    }

    @Test("each brief wears its own art: the same brief always the same, another day or topic another")
    func ownArt() throws {
        let words = SamplePodcastsData.words
        let today = try #require(words.square(.brief(Self.brief("2025-10-21"))))
        let again = try #require(words.square(.brief(Self.brief("2025-10-21"))))
        let yesterday = try #require(words.square(.brief(Self.brief("2025-10-20"))))
        let otherTopic = try #require(words.square(.brief(Self.brief("2025-10-21", title: "a slower monday"))))
        #expect(today.art == .brief)
        let art = try #require(today.briefArt)
        #expect(art == again.briefArt)
        #expect(art != yesterday.briefArt)
        #expect(art != otherTopic.briefArt)
        #expect(art.recipe.shaderPoints == again.briefArt?.recipe.shaderPoints)
        #expect(art.recipe.shaderPoints != yesterday.briefArt?.recipe.shaderPoints)
        // the big card wears the same art as the square would
        #expect(words.hero(Self.brief("2025-10-21"))?.briefArt == art)
    }

    @Test("a fortnight of briefs is not one blue: several palettes, every point on the panel")
    func varietyWithinTheFamily() {
        let arts = (1 ... 14).map { BriefArt(topic: "three things moved since yesterday", date: String(format: "2025-10-%02d", $0)) }
        #expect(Set(arts.map(\.palette)).count >= 3)
        for art in arts {
            for blob in art.recipe.blobs {
                #expect((0 ... 1).contains(blob.x) && (0 ... 1).contains(blob.y))
                #expect(blob.radius > 0)
            }
        }
    }

    @Test("the seed is stable across launches (not Swift's per-process hash)")
    func stableSeed() {
        #expect(BriefArt.seed("abc") == BriefArt.seed("abc"))
        // FNV-1a 64 of "a" (a published test vector)
        #expect(BriefArt.seed("a") == 0xAF63_DC4C_8601_EC8C)
    }
}
