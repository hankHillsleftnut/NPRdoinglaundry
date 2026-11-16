//
//  TeaseModel.swift
//  FR.b5.tease, ON-11: your real first episode rises as the player sheet and plays on its own for 10 s.
//  `load()` reads the episode by id (its lines, with start times when the brain stored them), hands the
//  player the item and plays. A watch on the player's position and state ends the tease at the limit or
//  at the end of the audio; collapse ends it too. `onEnded` fires exactly once, and the sound is paused
//  before it. A fetch that fails still makes the sheet (title only, no lines): the transport shows its
//  failed or offline look with retry, and collapse still moves on. `limit: nil` plays to the end (first
//  home replays it that way, and its collapse leaves the episode playing in the mini player). Nothing here logs: the title and the lines are the person's.
//
import Foundation
import Observation

@MainActor @Observable
final class TeaseModel {
    /// How long the tease plays on its own (founder decision 11).
    static let teaseLength: Double = 10

    /// The sheet the host raises. Made once, by `load()`, when the lines are known; nil before.
    private(set) var sheet: PlayerSheetModel?

    @ObservationIgnored private let episodeID: String
    @ObservationIgnored private let title: String
    @ObservationIgnored private let podcasts: any Flows.PodcastsData
    @ObservationIgnored private let playback: any Flows.Playback
    @ObservationIgnored private let limit: Double?
    @ObservationIgnored private let onEnded: () -> Void
    @ObservationIgnored private var hasEnded = false
    @ObservationIgnored private var isWatching = false
    @ObservationIgnored private var hasLoaded = false

    init(
        episodeID: String,
        title: String,
        podcasts: any Flows.PodcastsData,
        playback: any Flows.Playback,
        limit: Double? = TeaseModel.teaseLength,
        onEnded: @escaping () -> Void
    ) {
        self.episodeID = episodeID
        self.title = title
        self.podcasts = podcasts
        self.playback = playback
        self.limit = limit
        self.onEnded = onEnded
    }

    /// Reads the episode, makes the sheet, loads the player and plays. Once.
    func load() async {
        guard !hasLoaded, !hasEnded else { return }
        hasLoaded = true
        let item: Flows.PlaybackItem
        let transcript: Flows.Transcript
        switch await podcasts.episode(id: episodeID) {
        case let .success(episode):
            item = Self.item(for: episode)
            transcript = Self.transcript(for: episode)
        case .failure:
            // the sheet still rises, with the hero's title and no lines; the player shows its failed or offline look
            item = Flows.PlaybackItem(id: episodeID, kind: .episode, title: title, parts: [], durationSeconds: nil)
            transcript = Flows.Transcript(itemID: episodeID, lines: [])
        }
        guard !hasEnded else { return }
        sheet = PlayerSheetModel(playback: playback, transcript: transcript) { [weak self] in self?.end() }
        watch()
        // first home's card tapped again while its episode sits in the mini player: the sheet rises on it where it
        // is (a load would send it back to 0:00); anything else, or an episode that ended or failed, loads and plays
        if !Self.alreadyOn(item: playback.item, state: playback.state, episodeID: item.id) {
            await playback.load(item)
            guard !hasEnded else { return }
            playback.play()
        }
        check()
    }

    /// The page went away: the sound stops and nothing more is watched. Does not report an end.
    func pageLeft() {
        isWatching = false
        playback.pause()
    }

    // MARK: Private

    /// Ends the tease: pause first, then tell the host, once. With no limit (first home plays the whole
    /// episode), the collapse leaves it playing: it docks into the one mini player at the bottom (F274).
    private func end() {
        guard !hasEnded else { return }
        hasEnded = true
        isWatching = false
        if Self.pausesAtEnd(limit: limit) {
            playback.pause()
        }
        onEnded()
    }

    /// The first-run tease stops at its end; first home's whole episode keeps playing past its sheet.
    static func pausesAtEnd(limit: Double?) -> Bool {
        limit != nil
    }

    /// The one player already holds this episode with sound to go on with (playing, loading or paused).
    static func alreadyOn(item: Flows.PlaybackItem?, state: Flows.PlaybackState, episodeID: String) -> Bool {
        guard item?.id == episodeID else { return false }
        switch state {
        case .buffering, .playing, .paused: return true
        case .idle, .ended, .failed, .offline: return false
        }
    }

    private func check() {
        guard !hasEnded else { return }
        if playback.state == .ended {
            end()
        } else if let limit, playback.item?.id == episodeID, playback.position >= limit {
            end()
        }
    }

    /// Looks at the player whenever its position or state changes, until the tease ends.
    private func watch() {
        guard !isWatching, !hasEnded else { return }
        isWatching = true
        observe()
    }

    private func observe() {
        guard isWatching, !hasEnded else { return }
        withObservationTracking {
            _ = playback.position
            _ = playback.state
        } onChange: { [weak self] in
            // the change is announced before it lands: look one hop later
            Task { @MainActor [weak self] in
                guard let self, isWatching else { return }
                check()
                observe()
            }
        }
    }

    private static func item(for episode: Backend.Podcasts.Episode) -> Flows.PlaybackItem {
        Flows.PlaybackItem(
            id: episode.id, kind: .episode, title: episode.title,
            parts: episode.chapters.map { Flows.PlaybackItem.Part(id: $0.index, title: $0.title, text: "", startSeconds: $0.startSeconds) },
            durationSeconds: episode.durationSeconds
        )
    }

    /// The episode's lines, each with its start when it has one; an episode without lines shows its description as one untimed line.
    private static func transcript(for episode: Backend.Podcasts.Episode) -> Flows.Transcript {
        if !episode.lines.isEmpty {
            return Flows.Transcript(
                itemID: episode.id,
                lines: episode.lines.map { Flows.TranscriptLine(id: $0.index, text: $0.text, startSeconds: $0.startSeconds) }
            )
        }
        let words = episode.description?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let lines = words.isEmpty ? [] : [Flows.TranscriptLine(id: 0, text: words, startSeconds: nil)]
        return Flows.Transcript(itemID: episode.id, lines: lines)
    }
}
