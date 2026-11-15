//
//  LiveShellRoot.swift
//  FR.b7b.shell (R1 wiring, Q-G 2 Nov): the release root's home. The tab shell with all four tabs: the
//  journal tab is the live journal (first day included), goals shows the live read (GL.mount, R1),
//  You is live (YO.mount), podcasts is the live library (PC.live.tab), and
//  the mini-player floats above the bar while an episode is loaded (PC.live.mini). The shell owns the tab
//  bar and each tab's context, so the journal knows when it is hidden.
//
import SwiftUI

struct LiveShellRoot: View {
    /// What a tab shows on the root.
    enum Content: Equatable {
        case journal
        case podcasts
        case goals
        case you
        case empty(RTab)
    }

    /// Every tab is in the bar and can be chosen.
    static let available = Set(RTab.allCases)

    static func content(for tab: RTab) -> Content {
        switch tab {
        case .journal: .journal
        case .podcasts: .podcasts
        case .goals: .goals
        case .you: .you
        default: .empty(tab)
        }
    }

    /// The mini-player shows for what the one player holds, a brief or an episode (F274), never for nothing.
    static func showsMiniPlayer(item: Flows.PlaybackItem?, state: Flows.PlaybackState) -> Bool {
        MiniPlayerContent.shows(item: item, state: state)
    }

    /// Only the hand-off in this launch pops the first episode (the root's `celebrate`).
    let celebrate: Bool

    @Environment(Platform.AppEnvironment.self) private var platform
    @State private var model: ShellModel

    init(celebrate: Bool = false) {
        self.celebrate = celebrate
        // F274: arriving from first run, first home is up before the journal has read it, so the bottom mini player
        // never shows under the paywall's fading one (the journal then confirms it)
        _model = State(initialValue: ShellModel(selection: .journal, available: LiveShellRoot.available, firstHomeShowing: celebrate))
    }

    var body: some View {
        ShellPage(model: model, miniPlayer: miniPlayer) { tab, _ in
            switch Self.content(for: tab) {
            case .journal:
                AnyView(LiveJournalRoot(celebrate: celebrate))
            case .podcasts:
                AnyView(LivePodcastsTab())
            case .goals:
                AnyView(LiveGoalsRoot())
            case .you:
                AnyView(LiveYouRoot())
            case let .empty(tab):
                AnyView(EmptyTabPage(tab: tab))
            }
        }
        // the person's library and the one player, for the episode sheet and the mini-player (PC.live.tab, PC.live.mini)
        .environment(\.podcastsData, platform.person?.podcastsData)
        .environment(\.playback, platform.playback)
    }

    /// Nil when there is nothing to show: the shell's own transition and padding rules then apply.
    private var miniPlayer: AnyView? {
        guard Self.showsMiniPlayer(item: platform.playback?.item, state: platform.playback?.state ?? .idle) else { return nil }
        return AnyView(LiveMiniPlayer(shell: model))
    }
}
