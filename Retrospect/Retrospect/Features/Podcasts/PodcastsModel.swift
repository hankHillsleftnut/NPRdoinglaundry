//
//  PodcastsModel.swift
//  V2.podcasts.a · PC-1 podcasts (Paper p-J-0 1FSA-0): what the library page shows, worded. The page
//  reads only this; the model reads only `Flows.PodcastsData` (#195's seam), so the sample and the
//  live library plug in the same way. Dates and lengths are worded here, never in the view.
//
import Foundation
import Observation

/// The artwork a tile wears (the gradient.mesh* recipes; the view picks the recipe).
enum EpisodeArt: Equatable {
    case weekly, brief, first, calls
}

/// PC-1's big card: the newest ready item, an episode or a brief (Paper 1FUK-0; Founder, 5 Nov).
struct EpisodeHero: Equatable, Identifiable {
    let id: String
    /// The panel's corner line ("this week · 12 min").
    let label: String
    let title: String
    /// Up to three chapter titles ("mornings, the standup, sleep"); nil for a legacy episode.
    let subline: String?
    let art: EpisodeArt
    /// A brief's own art (change 15, F104); nil wears `art`'s recipe.
    var briefArt: BriefArt?
}

/// One square under "earlier" (Paper 1FUE-0 …).
struct EpisodeSquare: Equatable, Identifiable {
    let id: String
    let title: String
    /// "tue 21 oct · 4 min".
    let meta: String
    let art: EpisodeArt
    /// A brief's own art (change 15, F104); nil wears `art`'s recipe.
    var briefArt: BriefArt?
}

/// The worded library.
struct PodcastsContent: Equatable {
    let hero: EpisodeHero?
    let earlier: [EpisodeSquare]

    var isEmpty: Bool {
        hero == nil && earlier.isEmpty
    }
}

@MainActor
@Observable
final class PodcastsModel {
    /// Everything the page can be.
    enum ViewState: Equatable {
        case loading
        case content(PodcastsContent)
        /// Nothing made yet: the first episode comes on sunday.
        case empty
        /// Offline: what was last shown stays (nil when nothing was).
        case offline(PodcastsContent?)
        case failed
    }

    /// The play is drawn ahead of the player (V2.podcasts.d): VoiceOver says so.
    static let notAvailableYet = "not available yet"

    private let data: any Flows.PodcastsData
    /// The words, worded against the day they were last looked at (F104: never the day the tab was made).
    private var words: EpisodeWords
    /// "Now", read again whenever the page loads or comes back; nil keeps the given words' day (the sample).
    @ObservationIgnored private let clock: (() -> Date)?
    /// The zone the days are worded in, read again with the clock; nil keeps the calendar's own zone.
    @ObservationIgnored private let zone: (() -> TimeZone)?

    /// Words fixed to one day (the sample, the launcher and the tests).
    init(data: any Flows.PodcastsData, words: EpisodeWords) {
        self.data = data
        self.words = words
        clock = nil
        zone = nil
    }

    /// Words that follow the clock: the live tab, which stays alive across midnight (F104). With no
    /// calendar given they follow the device's zone too (`Calendar.current` alone is a snapshot); a
    /// given calendar keeps its zone unless a zone source is given.
    init(
        data: any Flows.PodcastsData,
        calendar: Calendar? = nil,
        clock: @escaping () -> Date = { .now },
        zone: (() -> TimeZone)? = nil
    ) {
        self.data = data
        let zone = zone ?? (calendar == nil ? { .current } : nil)
        var calendar = calendar ?? .current
        if let zone {
            calendar.timeZone = zone()
        }
        words = EpisodeWords(now: clock(), calendar: calendar)
        self.clock = clock
        self.zone = zone
    }

    var viewState: ViewState {
        Self.viewState(data.state, words: words)
    }

    /// Loads that ended on the failed page (the first load and every retry that fails again), so the page can
    /// tell VoiceOver each time: a retry that fails leaves `viewState` unchanged, and nothing else would say so.
    private(set) var failedAttempts = 0

    /// The newest look got no answer: what is shown may be old.
    var wentUnanswered: Bool {
        data.wentUnanswered
    }

    func load() async {
        rewordForToday()
        await data.library()
        countFailure()
    }

    func retry() async {
        rewordForToday()
        await data.refresh()
        countFailure()
    }

    private func countFailure() {
        if viewState == .failed {
            failedAttempts += 1
        }
    }

    /// The day turned since the words were made (the app stayed open overnight, or came back the next
    /// morning), or the zone changed (a flight): word the library against today here, so yesterday's
    /// brief stops saying "today's". The words are rebuilt whole, so days parse and print in one zone.
    func rewordForToday() {
        guard let clock else { return }
        let now = clock()
        var calendar = words.calendar
        if let zone {
            calendar.timeZone = zone()
        }
        guard calendar.timeZone != words.calendar.timeZone || !calendar.isDate(now, inSameDayAs: words.now) else { return }
        words = EpisodeWords(now: now, calendar: calendar)
    }

    #if DEBUG
    /// Only the nightly sample has cursor pages; the live seam is unchanged.
    func loadMoreSample() {
        (data as? SamplePodcastsData)?.loadMore()
    }
    #endif

    /// The seam's state, worded for the page.
    static func viewState(_ state: Flows.Podcasts.LibraryState, words: EpisodeWords) -> ViewState {
        switch state {
        case .loading:
            return .loading
        case let .content(library):
            let content = words.content(library)
            return content.isEmpty ? .empty : .content(content)
        case let .offline(library):
            return .offline(library.map(words.content))
        case .failed:
            return .failed
        }
    }
}

/// Words for the library's dates and lengths, in the page's lowercase voice.
struct EpisodeWords {
    /// "Today" for the brief titles ("today's brief") and the hero's "this week".
    let now: Date
    let calendar: Calendar
    /// One formatter per pattern, made once (a library re-words on every read).
    private let dayFormatter: DateFormatter
    private let weekdayFormatter: DateFormatter

    init(now: Date = .now, calendar: Calendar = .current) {
        self.now = now
        self.calendar = calendar
        dayFormatter = Self.formatter("EEE d MMM", calendar: calendar)
        weekdayFormatter = Self.formatter("EEEE", calendar: calendar)
    }

    func content(_ library: Flows.Podcasts.Library) -> PodcastsContent {
        PodcastsContent(
            hero: lead(library),
            earlier: library.items.compactMap(square)
        )
    }

    /// The big card: the library's lead (the server already left it out of the items); a server that sends none, or a lead
    /// this build can't word, shows the newest episode as before.
    private func lead(_ library: Flows.Podcasts.Library) -> EpisodeHero? {
        switch library.lead {
        case let .episode(episode):
            return hero(episode)
        case let .brief(brief):
            if let card = hero(brief) {
                return card
            }
        case .unknown, nil:
            break
        }
        return library.hero.map(hero)
    }

    /// A brief on the big card: "today's brief", "today · 4 min"; nil for a day that doesn't read.
    func hero(_ brief: Backend.Podcasts.BriefSummary) -> EpisodeHero? {
        guard let date = Self.isoDay(brief.date, calendar: calendar) else { return nil }
        let when = calendar.isDate(date, inSameDayAs: now) ? "today" : day(date)
        return EpisodeHero(
            id: brief.id,
            label: brief.durationSeconds.map { "\(when) · \(minutes($0))" } ?? when,
            title: briefTitle(date),
            subline: nil,
            art: .brief,
            briefArt: BriefArt(topic: brief.title, date: brief.date)
        )
    }

    func hero(_ episode: Flows.Podcasts.EpisodeSummary) -> EpisodeHero {
        // "this week" only while it is this week's; an older newest episode says its day
        let when = episode.kind == .first ? "your first episode" : (isThisWeek(episode.createdAt) ? "this week" : day(episode.createdAt))
        return EpisodeHero(
            id: episode.id,
            label: "\(when) · \(minutes(episode.durationSeconds))",
            title: episode.title,
            subline: episode.about,
            art: episode.kind == .first ? .first : .weekly
        )
    }

    func square(_ item: Backend.Podcasts.LibraryItem) -> EpisodeSquare? {
        switch item {
        case let .episode(episode):
            return EpisodeSquare(
                id: episode.id,
                title: episode.title,
                meta: "\(day(episode.createdAt)) · \(minutes(episode.durationSeconds))",
                // an earlier weekly wears the calls mesh as Paper draws it (PCD-2: per-episode art is a question)
                art: episode.kind == .first ? .first : .calls
            )
        case let .brief(brief):
            guard let date = Self.isoDay(brief.date, calendar: calendar) else { return nil }
            let meta = brief.durationSeconds.map { "\(day(date)) · \(minutes($0))" } ?? day(date)
            return EpisodeSquare(
                id: brief.id, title: briefTitle(date), meta: meta, art: .brief,
                briefArt: BriefArt(topic: brief.title, date: brief.date)
            )
        case .unknown:
            return nil
        }
    }

    /// "today's brief"; the weekday's within the last week ("monday's brief"); older, its date
    /// ("brief · tue 14 oct"), since a weekday would then name two days. Worded against `now`.
    func briefTitle(_ date: Date) -> String {
        if calendar.isDate(date, inSameDayAs: now) {
            return "today's brief"
        }
        if let weekAgo = calendar.date(byAdding: .day, value: -6, to: calendar.startOfDay(for: now)), date >= weekAgo {
            return "\(weekdayFormatter.string(from: date).lowercased())'s brief"
        }
        return "brief · \(day(date))"
    }

    /// "tue 21 oct".
    func day(_ date: Date) -> String {
        dayFormatter.string(from: date).lowercased()
    }

    /// Made within the last seven days.
    func isThisWeek(_ date: Date) -> Bool {
        guard let weekAgo = calendar.date(byAdding: .day, value: -7, to: now) else { return false }
        return date > weekAgo && date <= now
    }

    /// Whole minutes, never "0 min".
    func minutes(_ seconds: Double) -> String {
        "\(max(1, Int((seconds / 60).rounded()))) min"
    }

    /// A Gregorian calendar in the given zone: the page's fixed English day words are Gregorian.
    static func gregorian(in zone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar
    }

    private static func formatter(_ pattern: String, calendar: Calendar) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = gregorian(in: calendar.timeZone)
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = pattern
        return formatter
    }

    /// A contract `YYYY-MM-DD` day, at the start of that day in the person's zone. Anything else
    /// (extra or non-numeric parts, an impossible day like 31 feb) is refused, never rolled over.
    static func isoDay(_ text: String, calendar: Calendar) -> Date? {
        // contract days are Gregorian whatever calendar the person uses; only the zone is theirs
        let calendar = gregorian(in: calendar.timeZone)
        let parts = text.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3, parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isASCII) && $0.allSatisfy(\.isNumber) }) else {
            return nil
        }
        let numbers = parts.compactMap { Int($0) }
        guard numbers.count == 3 else { return nil }
        let components = DateComponents(year: numbers[0], month: numbers[1], day: numbers[2])
        guard let date = calendar.date(from: components) else { return nil }
        let back = calendar.dateComponents([.year, .month, .day], from: date)
        guard back.year == numbers[0], back.month == numbers[1], back.day == numbers[2] else { return nil }
        return date
    }
}
