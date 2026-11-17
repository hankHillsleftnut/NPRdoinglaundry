//
//  SessionSoundInput.swift
//  F382: what the session cues read from the app: the episode sheet that is up, and what the one player holds.
//  Only episodes are sessions for now (briefs and voice sessions come with the Path plan).
//
import SwiftUI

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

/// Plays the session cues for what the app shows and plays (F382). One per shell, as a leaf behind it: the reads of
/// the sheet and the player happen in this view's body, so a sheet rising or going re-runs only this, never the
/// shell's root (PR #418 M1; #419 took that rebuild out of the shell).
struct SessionSoundsProbe: View {
    let model: ShellModel
    let playback: (any Flows.Playback)?
    /// Made on the first moment, not in the initialiser, so a new probe value costs nothing (L4).
    @State private var driver: RSessionSoundDriver?

    var body: some View {
        Color.clear
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onChange(of: RSessionSoundTracker.Input(sheet: model.sheet, item: playback?.item, state: playback?.state ?? .idle), initial: true) { _, now in
                let driver = driver ?? RSessionSoundDriver()
                self.driver = driver
                driver.take(now)
            }
            .task { RSessionSoundPlayer.shared.prepare() }
    }
}
