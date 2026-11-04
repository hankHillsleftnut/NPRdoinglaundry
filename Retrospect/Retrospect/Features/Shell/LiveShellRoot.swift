//
//  LiveShellRoot.swift
//  FR.b7b.shell (R1 wiring, Q-G 2 Nov): the release root's home. The tab shell with all four tabs: the
//  journal tab is the live journal (first day included), goals shows the live read (GL.mount, R1,
//  Q-G, 3 Nov), You is live (YO.mount), and podcasts shows an empty tab until its screen is wired. No mini-player yet: it mounts with
//  PC.live.tab. The shell owns the tab bar and each tab's context, so the journal knows when it is hidden.
//
import SwiftUI

struct LiveShellRoot: View {
    /// What a tab shows on the root.
    enum Content: Equatable {
        case journal
        case goals
        case you
        case empty(RTab)
    }

    /// Every tab is in the bar and can be chosen.
    static let available = Set(RTab.allCases)

    static func content(for tab: RTab) -> Content {
        switch tab {
        case .journal: .journal
        case .goals: .goals
        case .you: .you
        default: .empty(tab)
        }
    }

    /// Only the hand-off in this launch pops the first episode (the root's `celebrate`).
    var celebrate = false

    @State private var model = ShellModel(selection: .journal, available: LiveShellRoot.available)

    var body: some View {
        ShellPage(model: model, miniPlayer: nil) { tab, _ in
            switch Self.content(for: tab) {
            case .journal:
                AnyView(LiveJournalRoot(celebrate: celebrate))
            case .goals:
                AnyView(LiveGoalsRoot())
            case .you:
                AnyView(LiveYouRoot())
            case let .empty(tab):
                AnyView(EmptyTabPage(tab: tab))
            }
        }
    }
}
