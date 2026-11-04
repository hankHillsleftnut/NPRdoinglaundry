//
//  EpisodeSheetModel.swift
//  PC.live.player · what the episode sheet does when it rises: asks for the episode, builds the player sheet on
//  its words, loads it and plays (a tap plays). Signed out: the sheet goes and nothing shows. Any other failure:
//  the sheet still rises with the title and no lines, and the load of an item with no parts fails through the
//  player's resolve path, so the transport shows failed/offline with its retry. Collapse pauses until the
//  mini-player gives the audio a visible control.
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
        switch await podcasts.episode(id: episodeID) {
        case let .success(episode):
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

    /// Pauses the player and hands the collapse on, once.
    func collapse() {
        guard !hasCollapsed else { return }
        playback.pause()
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
