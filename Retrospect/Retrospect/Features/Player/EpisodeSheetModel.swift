//
//  EpisodeSheetModel.swift
//  PC.live.player · what the episode sheet does when it rises: asks for the episode, builds the player sheet on
//  its words, loads it and plays (a tap plays). Signed out: the sheet goes and nothing shows. Any other failure:
//  the sheet still rises with the title and no lines, and the load of an item with no parts fails through the
//  player's resolve path, so the transport shows failed/offline with its retry. Collapse no longer pauses
//  (PC.live.mini): the sheet goes down, the audio goes on and the mini-player is its control. Opening the
//  episode that is already loaded attaches to it: no second request, no reload, no restart.
//
import Foundation
import Observation

@MainActor @Observable
final class EpisodeSheetModel {
    /// The sheet's own model; nil until the episode has answered.
    private(set) var sheet: PlayerSheetModel?
    /// The collapse is handed on once.
    private(set) var hasCollapsed = false

    let episodeID: String
    private let title: String?
    private let podcasts: any Flows.PodcastsData
    private let playback: any Flows.Playback
    @ObservationIgnored private let onCollapse: () -> Void
    /// PC.feedback: handed to the player sheet; nil leaves the "…" menu as it was.
    @ObservationIgnored private let feedback: ((Backend.Podcasts.FeedbackVerdict) -> Void)?
    private var started = false
    /// The words of the episode last opened, so re-opening it from the mini-player needs no second request.
    private static var lastTranscript: Flows.Transcript?

    init(
        episodeID: String,
        title: String?,
        podcasts: any Flows.PodcastsData,
        playback: any Flows.Playback,
        onCollapse: @escaping () -> Void,
        feedback: ((Backend.Podcasts.FeedbackVerdict) -> Void)? = nil
    ) {
        self.episodeID = episodeID
        self.title = title
        self.podcasts = podcasts
        self.playback = playback
        self.onCollapse = onCollapse
        self.feedback = feedback
    }

    /// Runs once per rise.
    func load() async {
        guard !started else { return }
        started = true
        if alreadyLoaded {
            attachToLoaded()
            return
        }
        switch await podcasts.episode(id: episodeID) {
        case let .success(episode):
            Self.lastTranscript = episode.transcript
            sheet = makeSheet(transcript: episode.transcript)
            await playback.load(episode.playbackItem)
            playback.play()
        case let .failure(failure):
            if failure.kind == .signedOut {
                finish()
                return
            }
            sheet = makeSheet(transcript: Flows.Transcript(itemID: episodeID, lines: []))
            await playback.load(Flows.PlaybackItem(id: episodeID, kind: .episode, title: title ?? "", parts: [], durationSeconds: nil))
        }
    }

    /// Live episodes can have no chapters; a failed open must request the episode again.
    var alreadyLoaded: Bool {
        guard let item = playback.item, item.id == episodeID else { return false }
        switch playback.state {
        case .idle, .failed, .offline:
            return false
        case .buffering, .playing, .paused, .ended:
            return true
        }
    }

    /// Builds the sheet on the item the player already holds: no `episode(id:)` request, no `load`, no `play`.
    func attach() {
        guard !started else { return }
        started = true
        attachToLoaded()
    }

    private func attachToLoaded() {
        guard let item = playback.item else { return }
        if let kept = Self.lastTranscript, kept.itemID == episodeID {
            sheet = makeSheet(transcript: kept)
        } else {
            // the words were not kept: the chapters' own text, else none (the sheet still rises on the title)
            let lines = item.parts.filter { !$0.text.isEmpty }.map { Flows.TranscriptLine(id: $0.id, text: $0.text, startSeconds: $0.startSeconds) }
            sheet = makeSheet(transcript: Flows.Transcript(itemID: episodeID, lines: lines))
        }
    }

    /// Hands the collapse on, once. The audio goes on: the mini-player controls it.
    func collapse() {
        guard !hasCollapsed else { return }
        finish()
    }

    private func finish() {
        guard !hasCollapsed else { return }
        hasCollapsed = true
        onCollapse()
    }

    private func makeSheet(transcript: Flows.Transcript) -> PlayerSheetModel {
        PlayerSheetModel(playback: playback, transcript: transcript, onCollapse: { [weak self] in self?.collapse() }, feedback: feedback)
    }
}
