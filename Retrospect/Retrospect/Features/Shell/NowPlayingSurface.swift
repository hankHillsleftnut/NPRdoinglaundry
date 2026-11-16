//
//  NowPlayingSurface.swift
//  F274: exactly one now-playing surface, the mini player at the bottom. "something is playing" has one answer, read
//  here from the one player (`\.playback`): it holds an item, a brief or an episode, and isn't idle. The shell's bottom
//  mini player shows it (`LiveShellRoot`); the journal's brief slot reads the same answer and draws nothing shaped like
//  a player while it holds (`JournalViewModel.briefSlot`): playing today's brief hands it to the bottom, and the 56 pt
//  dock goes away. `NowPlayingSurfaceTests` walks every case and fails if two show.
//
import Foundation

@MainActor
enum NowPlayingSurface {
    /// Something is now playing: the one player holds a brief or an episode, and isn't idle. A brief that played to
    /// its end is over: the journal's done card (the "heard it" reminder with replay, change 55) takes it back.
    nonisolated static func isNowPlaying(item: Flows.PlaybackItem?, state: Flows.PlaybackState) -> Bool {
        guard let item, state != .idle else { return false }
        return !(item.kind == .brief && state == .ended)
    }

    /// What the journal's brief slot draws.
    enum BriefSlot: Equatable {
        /// The brief card: big, or docked to its 56 pt bar (change 55).
        case card(docked: Bool)
        /// The resume bar from the person's record (a started brief nothing holds).
        case resume
        /// Nothing: the bottom mini player is the one now-playing surface.
        case none

        /// Shaped like a player: the docked bar or the resume bar.
        var isPlayerShaped: Bool {
            switch self {
            case let .card(docked): docked
            case .resume: true
            case .none: false
            }
        }
    }

    /// The brief slot, from the brief's own shape and dock, and what the one player holds.
    /// - briefHeld: the player holds today's brief (any state but idle or ended): it is the bottom mini player now.
    static func briefSlot(shape: Flows.BriefShape, docked: Bool, briefHeld: Bool, nowPlaying: Bool) -> BriefSlot {
        if briefHeld {
            return .none
        }
        guard nowPlaying else {
            return shape == .mini ? .resume : .card(docked: docked)
        }
        // another item is the bottom mini player: nothing up here may look like a second one
        return shape == .mini || docked ? .none : .card(docked: false)
    }

    /// The shell's bottom mini player shows: something is playing, the keyboard is down, and first home isn't drawing
    /// the first episode in the journal's own slot (F58).
    static func bottomShows(nowPlaying: Bool, keyboardUp: Bool, selection: RTab, firstHomeShowing: Bool) -> Bool {
        nowPlaying && !keyboardUp && ShellModel.floatingMiniPlayerAllowed(selection: selection, firstHomeShowing: firstHomeShowing)
    }

    /// F299: the mini player is the journal's now-playing surface: something is playing and first home isn't holding
    /// it back. The keyboard only hides it for a moment, so it doesn't count (the card must not blink back while typing).
    static func journalShows(nowPlaying: Bool, firstHomeShowing: Bool) -> Bool {
        nowPlaying && ShellModel.floatingMiniPlayerAllowed(selection: .journal, firstHomeShowing: firstHomeShowing)
    }

    /// F299 (founder, 16 Nov): "if there is a mini player there shouldnt be a top your first episode is ready". First
    /// home's episode card shows only while there is no mini player.
    nonisolated static func firstEpisodeCardShows(miniPlayer: Bool) -> Bool {
        !miniPlayer
    }
}
