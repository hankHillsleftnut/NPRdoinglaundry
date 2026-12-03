import Foundation
@testable import Retrospect
import Testing

/// A library that fails every time it is asked.
private final class NeverLoads: Flows.PodcastsData {
    var state: Flows.Podcasts.LibraryState = .loading

    func library() async -> Flows.Podcasts.LibraryState {
        state = .failed(Flows.Failure(.server))
        return state
    }

    func refresh() async {
        state = .failed(Flows.Failure(.server))
    }

    func episode(id _: String) async -> Result<Flows.Podcasts.Episode, Flows.Failure> { .failure(Flows.Failure(.server)) }
}

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct PodcastsModelTests {
    private func model(_ scenario: PodcastsScenario) -> PodcastsModel {
        PodcastsModel(data: SamplePodcastsData(scenario: scenario), words: SamplePodcastsData.words)
    }

    @Test("at rest, word for word as Paper draws PC-1 (1FSA-0)")
    func asDrawn() throws {
        guard case let .content(content) = model(.rest).viewState else {
            Issue.record("expected content")
            return
        }
        let hero = try #require(content.hero)
        #expect(hero.label == "this week · 12 min")
        #expect(hero.title == "the week you stopped rushing")
        #expect(hero.subline == "mornings, the standup, sleep")
        #expect(hero.art == .weekly)
        #expect(content.earlier.map(\.title) == ["today's brief", "your first episode", "what the sunday calls keep coming back to", "monday's brief"])
        #expect(content.earlier.map(\.meta) == ["tue 21 oct · 4 min", "sun 12 oct · 5 min", "sun 19 oct · 11 min", "mon 20 oct · 3 min"])
        #expect(content.earlier.map(\.art) == [.brief, .first, .calls, .brief])
    }

    @Test("every seam state maps to one page state", arguments: [
        (PodcastsScenario.loading, "loading"),
        (.empty, "empty"),
        (.error, "failed"),
        (.offline, "offline"),
        (.rest, "content"),
    ])
    func states(scenario: PodcastsScenario, expected: String) {
        let name = switch model(scenario).viewState {
        case .loading: "loading"
        case .content: "content"
        case .empty: "empty"
        case .offline: "offline"
        case .failed: "failed"
        }
        #expect(name == expected)
    }

    @Test("offline keeps the last library under the offline line; offline with nothing shows nothing")
    func offlineKeepsLibrary() {
        guard case let .offline(kept) = model(.offline).viewState else {
            Issue.record("expected offline")
            return
        }
        #expect(kept?.hero?.title == "the week you stopped rushing")
        #expect(PodcastsModel.viewState(.offline(nil), words: SamplePodcastsData.words) == .offline(nil))
    }

    @Test("a library with no hero and no items is the empty page, not an empty scroll")
    func emptyLibrary() {
        #expect(model(.empty).viewState == .empty)
    }

    @Test("try again after an error loads the library")
    func retry() async {
        let page = model(.error)
        #expect(page.viewState == .failed)
        await page.retry()
        guard case .content = page.viewState else {
            Issue.record("expected content after retry")
            return
        }
    }

    @Test("every load that ends on the failed page is counted, so VoiceOver hears a retry that fails again")
    func failedAttempts() async {
        let stuck = PodcastsModel(data: NeverLoads(), words: SamplePodcastsData.words)
        #expect(stuck.failedAttempts == 0)
        await stuck.load()
        #expect(stuck.viewState == .failed)
        #expect(stuck.failedAttempts == 1)
        // the state does not change on a retry that fails, only the count
        await stuck.retry()
        #expect(stuck.viewState == .failed)
        #expect(stuck.failedAttempts == 2)
        // a retry that works is not a failure
        let page = model(.error)
        await page.retry()
        #expect(page.failedAttempts == 0)
        #expect(PodcastsPage.failedSpoken == "the podcasts didn't load. your episodes are safe. it's the connection to them.")
    }

    @Test("lengths are whole minutes and never zero")
    func minutes() {
        let words = SamplePodcastsData.words
        #expect(words.minutes(720) == "12 min")
        #expect(words.minutes(20) == "1 min")
        #expect(words.minutes(89) == "1 min")
        #expect(words.minutes(91) == "2 min")
    }

    @Test("a brief from today is today's; another day is named by its weekday; a bad date is skipped")
    func briefTitles() {
        let words = SamplePodcastsData.words
        let brief = { (date: String) in
            words.square(.brief(.init(id: date, date: date, title: "", durationSeconds: nil, hasAudio: false)))
        }
        #expect(brief("2025-10-21")?.title == "today's brief")
        #expect(brief("2025-10-19")?.title == "sunday's brief")
        #expect(brief("2025-10-19")?.meta == "sun 19 oct")
        #expect(brief("not a day") == nil)
        #expect(words.square(.unknown) == nil)
    }

    @Test("the first episode as the hero says so and wears its own mesh")
    func firstAsHero() {
        let first = Flows.Podcasts.EpisodeSummary(
            id: "f", kind: .first, number: 1, title: "your first episode", about: nil, durationSeconds: 300,
            timing: .measured, createdAt: SamplePodcastsData.now, coversFrom: nil, coversTo: nil, hasAudio: true
        )
        let hero = SamplePodcastsData.words.hero(first)
        #expect(hero.label == "your first episode · 5 min")
        #expect(hero.art == .first)
        #expect(hero.subline == nil)
    }

    @Test("a contract day is read strictly: impossible days and stray parts are refused, never rolled over")
    func strictDays() {
        let calendar = SamplePodcastsData.words.calendar
        #expect(EpisodeWords.isoDay("2025-10-21", calendar: calendar) != nil)
        #expect(EpisodeWords.isoDay("2025-02-31", calendar: calendar) == nil)
        #expect(EpisodeWords.isoDay("2025-x-10-21", calendar: calendar) == nil)
        #expect(EpisodeWords.isoDay("2025-10-", calendar: calendar) == nil)
        #expect(EpisodeWords.isoDay("2025-13-01", calendar: calendar) == nil)
    }

    @Test("a contract day reads the same under a non-Gregorian calendar, and the words stay Gregorian")
    func nonGregorianCalendar() throws {
        var buddhist = Calendar(identifier: .buddhist)
        buddhist.timeZone = SamplePodcastsData.words.calendar.timeZone
        let parsed = try #require(EpisodeWords.isoDay("2025-10-21", calendar: buddhist))
        #expect(parsed == EpisodeWords.isoDay("2025-10-21", calendar: SamplePodcastsData.words.calendar))
        let words = EpisodeWords(now: SamplePodcastsData.now, calendar: buddhist)
        #expect(words.day(parsed) == "tue 21 oct")
    }

    @Test("a newest weekly older than a week says its day, not \"this week\"")
    func olderHero() {
        let words = SamplePodcastsData.words
        let old = Flows.Podcasts.EpisodeSummary(
            id: "o", kind: .weekly, number: 1, title: "an older week", about: nil, durationSeconds: 600,
            timing: .measured, createdAt: SamplePodcastsData.now.addingTimeInterval(-10 * 86400), coversFrom: nil, coversTo: nil, hasAudio: true
        )
        #expect(words.hero(old).label == "sat 11 oct · 10 min")
        #expect(words.hero(SamplePodcastsData.hero).label == "this week · 12 min")
    }

    @Test("a hero and an episode square open the episode; a brief square opens its brief by id")
    func tilesOpen() {
        let hero = EpisodeHero(id: "h", label: "l", title: "t", subline: nil, art: .weekly)
        #expect(PodcastsPage.sheet(for: hero) == .episode(id: "h"))
        #expect(PodcastsPage.sheet(for: EpisodeSquare(id: "e", title: "t", meta: "m", art: .calls)) == .episode(id: "e"))
        #expect(PodcastsPage.sheet(for: EpisodeSquare(id: "b", title: "t", meta: "m", art: .brief)) == .brief(id: "b"))
    }

    // MARK: The newest item leads, brief or episode (Founder, 5 Nov, F65)

    private func library(lead: Backend.Podcasts.LibraryItem?, items: [Backend.Podcasts.LibraryItem]) -> Flows.Podcasts.Library {
        Flows.Podcasts.Library(hero: SamplePodcastsData.hero, lead: lead, upcoming: .nothing, items: items, nextCursor: nil)
    }

    private let todaysBrief = Backend.Podcasts.BriefSummary(id: "brief-today", date: "2025-10-21", title: "x", durationSeconds: 240, hasAudio: true)

    @Test("a brief that leads is the big card: today's brief, today's length, art brief, and opens the brief's sheet")
    func briefNewest() throws {
        let content = SamplePodcastsData.words.content(library(lead: .brief(todaysBrief), items: [.episode(SamplePodcastsData.hero)]))
        let hero = try #require(content.hero)
        #expect(hero.id == "brief-today" && hero.title == "today's brief" && hero.label == "today · 4 min" && hero.art == .brief)
        #expect(hero.subline == nil)
        #expect(PodcastsPage.sheet(for: hero) == .brief(id: "brief-today"))
        // the newest episode is an ordinary square under "earlier"
        #expect(content.earlier.map(\.id) == [SamplePodcastsData.hero.id])
    }

    @Test("an episode that leads is the big card and opens the episode; the brief stays a square")
    func episodeNewest() throws {
        let content = SamplePodcastsData.words.content(library(lead: .episode(SamplePodcastsData.hero), items: [.brief(todaysBrief)]))
        let hero = try #require(content.hero)
        #expect(hero.id == SamplePodcastsData.hero.id && hero.art == .weekly)
        #expect(PodcastsPage.sheet(for: hero) == .episode(id: SamplePodcastsData.hero.id))
        #expect(content.earlier.map(\.id) == ["brief-today"])
    }

    @Test("the lead is never also under earlier: the page draws the items as sent, and the card is the lead alone")
    func noDuplicate() {
        let content = SamplePodcastsData.words.content(library(lead: .brief(todaysBrief), items: [.episode(SamplePodcastsData.hero)]))
        #expect(content.hero.map(\.id).map { id in content.earlier.contains { $0.id == id } } == false)
    }

    @Test("an older server (no lead) and a lead this build can't read both draw the hero, as before")
    func oldServerAndUnknownLead() throws {
        let older = SamplePodcastsData.words.content(library(lead: nil, items: []))
        #expect(older.hero?.id == SamplePodcastsData.hero.id && older.hero?.art == .weekly)
        let unknown = SamplePodcastsData.words.content(library(lead: .unknown, items: []))
        #expect(unknown.hero?.id == SamplePodcastsData.hero.id)
        let decoded = try Backend.Coding.decoder.decode(
            Flows.Podcasts.Library.self,
            from: Data(#"{"hero":null,"lead":{"kind":"clip","clip":{}},"items":[],"nextCursor":null}"#.utf8)
        )
        #expect(decoded.lead == nil && decoded.hero == nil)
        let none = try Backend.Coding.decoder.decode(Flows.Podcasts.Library.self, from: Data(#"{"hero":null,"items":[],"nextCursor":null}"#.utf8))
        #expect(none.lead == nil)
    }

    @Test("a brief from another day says its day on the card; a brief with a bad date falls back to the hero")
    func briefDays() throws {
        let words = SamplePodcastsData.words
        let monday = Backend.Podcasts.BriefSummary(id: "b", date: "2025-10-20", title: "x", durationSeconds: nil, hasAudio: true)
        #expect(words.hero(monday)?.label == "mon 20 oct" && words.hero(monday)?.title == "monday's brief")
        let bad = Backend.Podcasts.BriefSummary(id: "b", date: "2025-02-31", title: "x", durationSeconds: 60, hasAudio: true)
        #expect(words.content(library(lead: .brief(bad), items: [])).hero?.id == SamplePodcastsData.hero.id)
    }
}
