//
//  LiveFirstEpisode.swift
//  FR.b4.ready: the first-episode seam on the live podcast library. "Is it there yet?" is answered by
//  what the library shows: a hero with audio is ready, a hero without audio is unavailable, a quiet
//  week carries the server's line, and everything else (making, nothing, unknown, offline, failed,
//  still loading) reads as waiting, never as a made-without-audio episode. `since` is the first time
//  this seam looked, in memory only; the host can start it earlier with `beginWaiting()`, when getting
//  ready opens (the stack is built before the questions, so its own start is too early). After `stop()` it asks nothing and shows nothing new. Titles and
//  lines are the person's: `description` stays state-only and nothing here logs.
//
import Foundation
import Observation

@MainActor
@Observable
final class LiveFirstEpisode: Flows.FirstEpisode {
    private(set) var state: Flows.FirstEpisodeState

    @ObservationIgnored private let podcasts: any Flows.PodcastsData
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private var hasLooked = false
    @ObservationIgnored private var hasBegun = false
    @ObservationIgnored private var since: Date
    @ObservationIgnored private var stopped = false

    init(podcasts: any Flows.PodcastsData, now: @escaping () -> Date = { Date() }) {
        self.podcasts = podcasts
        self.now = now
        let start = now()
        since = start
        state = .waiting(since: start)
    }

    /// Getting ready is opening: the wait starts now, not when the person stack was built (before the questions and
    /// privacy). Once; the first look then keeps this time instead of starting the clock again, so the line
    /// never jumps back. A seam already looked at, or stopped, keeps its time.
    func beginWaiting() {
        guard !hasBegun, !hasLooked, !stopped else { return }
        hasBegun = true
        since = now()
        state = .waiting(since: since)
    }

    /// Freezes the seam: no more requests, and a library answer still on its way changes nothing.
    func stop() {
        stopped = true
    }

    func refresh() async {
        guard !stopped else { return }
        // the first look reads the kept library at once; later looks ask the server again
        let first = !hasLooked
        if first {
            hasLooked = true
            if !hasBegun {
                since = now()
            }
        }
        let shown = await shownLibrary(first: first)
        guard !stopped else { return }
        state = Self.state(for: shown, since: since)
    }

    private func shownLibrary(first: Bool) async -> Flows.Podcasts.LibraryState {
        if first {
            return await podcasts.library()
        }
        await podcasts.refresh()
        return podcasts.state
    }

    /// What a shown library says about the first episode (pure).
    static func state(for shown: Flows.Podcasts.LibraryState, since: Date) -> Flows.FirstEpisodeState {
        let library: Flows.Podcasts.Library?
        switch shown {
        case let .content(shownLibrary): library = shownLibrary
        case let .offline(kept): library = kept
        case .loading, .failed: library = nil
        }
        // what is on its way speaks first (the scope's fixtures carry a hero beside a making or quiet `upcoming`)
        switch library?.upcoming {
        case let .quietWeek(line, _): return .quiet(line: line)
        case .making: return .waiting(since: since)
        case .nothing, .unknown, nil: break
        }
        if let hero = library?.hero {
            if hero.hasAudio {
                let item = Flows.PlaybackItem(id: hero.id, kind: .episode, title: hero.title, parts: [], durationSeconds: hero.durationSeconds)
                return .ready(item, title: hero.title, durationSeconds: Int(hero.durationSeconds.rounded()))
            }
            return .unavailable(title: hero.title)
        }
        return .waiting(since: since)
    }
}
