//
//  LiveMiniPlayer.swift
//  PC.live.mini · the mini-player on the person's one player. It floats above the tab bar (ShellPage's slot) while
//  an episode is loaded and keeps playing across tabs: its well pauses and plays, its body opens the episode
//  sheet again on the item that is already loaded (no restart). The brief is not drawn with one (SCREEN-MAP row
//  52), and nothing loaded means no mini-player at all. `MiniPlayerContent` is the pure part: every word on it.
//
import SwiftUI

/// What the mini-player says for what the player holds.
struct MiniPlayerContent: Equatable {
    let title: String
    let subline: String
    let phase: RMiniPlayer.Phase
    let progress: Double
    let artwork: RArtworkRecipe

    /// The artwork is always the weekly recipe (a recipe is not Equatable), so it is left out of the comparison.
    static func == (lhs: MiniPlayerContent, rhs: MiniPlayerContent) -> Bool {
        lhs.title == rhs.title && lhs.subline == rhs.subline && lhs.phase == rhs.phase && lhs.progress == rhs.progress
    }

    /// Whether there is anything to draw: an episode is loaded and the player is not idle.
    static func shows(item: Flows.PlaybackItem?, state: Flows.PlaybackState) -> Bool {
        guard let item, item.kind == .episode else { return false }
        return state != .idle
    }

    static func make(
        item: Flows.PlaybackItem?,
        state: Flows.PlaybackState,
        position: Double,
        duration: Double?,
        currentPart: Int?
    ) -> MiniPlayerContent? {
        guard let item, shows(item: item, state: state) else { return nil }
        let length = duration ?? item.durationSeconds
        return MiniPlayerContent(
            title: item.title,
            subline: subline(item: item, state: state, position: position, duration: length, currentPart: currentPart),
            phase: phase(state),
            progress: progress(state: state, position: position, duration: length),
            artwork: RArtworkRecipes.weekly
        )
    }

    static func phase(_ state: Flows.PlaybackState) -> RMiniPlayer.Phase {
        switch state {
        case .playing: .playing
        case .paused, .ended, .idle: .paused
        case .buffering: .buffering
        case .failed, .offline: .failed
        }
    }

    static func progress(state: Flows.PlaybackState, position: Double, duration: Double?) -> Double {
        if state == .ended {
            return 1
        }
        guard let duration, duration > 0 else { return 0 }
        return min(max(position / duration, 0), 1)
    }

    /// "chapter 2 · the standup · 8 min left"; no chapter title: "8 min left"; the two failures say so.
    static func subline(item: Flows.PlaybackItem, state: Flows.PlaybackState, position: Double, duration: Double?, currentPart: Int?) -> String {
        switch state {
        case .failed: return "couldn't play"
        case .offline: return "offline"
        default: break
        }
        var words: [String] = []
        if let currentPart, let index = item.parts.firstIndex(where: { $0.id == currentPart }),
           let title = item.parts[index].title, !title.isEmpty {
            words += ["chapter \(index + 1)", title]
        }
        if let duration, duration - position > 0 {
            // a started minute counts: 7:18 left reads "8 min left"
            words.append("\(max(1, Int(((duration - position) / 60).rounded(.up)))) min left")
        }
        return words.joined(separator: " · ")
    }

    /// What a tap on the well does: pause while playing or loading, play otherwise (a failure retries the load).
    @MainActor
    static func tapWell(on playback: any Flows.Playback) {
        switch playback.state {
        case .playing, .buffering: playback.pause()
        default: playback.play()
        }
    }
}

struct LiveMiniPlayer: View {
    /// The shell that presents the episode sheet (over the bar).
    let shell: ShellModel
    @Environment(\.playback) private var playback

    var body: some View {
        if let playback,
           let item = playback.item,
           let content = MiniPlayerContent.make(
               item: item, state: playback.state, position: playback.position,
               duration: playback.duration, currentPart: playback.currentPart
           ) {
            RMiniPlayer(
                title: content.title,
                subline: content.subline,
                artwork: content.artwork,
                phase: content.phase,
                progress: content.progress,
                open: opener(for: item.id),
                well: { MiniPlayerContent.tapWell(on: playback) }
            )
        }
    }

    /// Re-presents the episode on the loaded item; nil where nothing can present (the body is then plain).
    private func opener(for id: String) -> (() -> Void)? {
        let sheet = AppSheet.episode(id: id)
        guard AppRoutes.isBuilt(sheet) else { return nil }
        return { [shell] in shell.present(sheet) }
    }
}
