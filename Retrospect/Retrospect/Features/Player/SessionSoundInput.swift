//
//  SessionSoundInput.swift
//  F382: what the session cues read from the app: the episode sheet that is up, and what the one player holds.
//  Only episodes are sessions for now (briefs and voice sessions come with the Path plan).
//
import Foundation

extension RSessionSoundTracker.Input {
    init(sheet: AppSheet?, item: Flows.PlaybackItem?, state: Flows.PlaybackState) {
        var presented: String?
        if case let .episode(id)? = sheet {
            presented = id
        }
        let held = item?.kind == .episode && state != .idle ? item?.id : nil
        self.init(presented: presented, held: held, sounding: held != nil && (state == .playing || state == .buffering))
    }
}
