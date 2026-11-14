//
//  EpisodePlayable.swift
//  PC.live.player · one mapping from an episode (contract 03 §3) to what the player takes: the item to load
//  (chapters become parts) and the words to read along with. Pure values; the sheet and the tease use it.
//
import Foundation

extension Backend.Podcasts.Episode {
    /// The item for the player: kind episode, a part per chapter (their titles and starts; the words live in the transcript).
    var playbackItem: Flows.PlaybackItem {
        Flows.PlaybackItem(
            id: id,
            kind: .episode,
            title: title,
            parts: chapters.map { .init(id: $0.index, title: $0.title, text: "", startSeconds: $0.startSeconds) },
            durationSeconds: durationSeconds,
            // the link this answer carried goes with the item: the player never asks for the episode again to get it
            audio: audio
        )
    }

    /// The episode's lines, timed when the episode is measured. No lines: the description (else the title) as one untimed line.
    /// A line that is only a performance tag has no words left and is dropped. Lines the backend did not time
    /// are placed by their share of the episode's length (F56, `estimatingStarts`).
    var transcript: Flows.Transcript {
        let shown = lines.map { Flows.TranscriptLine(id: $0.index, text: $0.text, startSeconds: $0.startSeconds) }.filter { !$0.text.isEmpty }
        guard !shown.isEmpty else {
            return Flows.Transcript(itemID: id, lines: [.init(id: 0, text: description ?? title, startSeconds: nil)])
        }
        return Flows.Transcript(itemID: id, lines: shown).estimatingStarts(duration: durationSeconds)
    }
}
