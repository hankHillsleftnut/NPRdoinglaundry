//
//  FirstRunShell+Launcher.swift
//  FLOW.edges.d (J3b): the tab shell first home sits in, for the sample flow host. Founder, 27 Oct (FH-Q1,
//  DECISIONS: "show all four tabs from day one"): first home is the journal tab inside the shell, and
//  podcasts, goals and you are live on their samples from the first day. Declared here, with the other
//  launcher wrappers, because it names the shell and the V2 tab pages (the dark folders): the debug sample
//  flow mounts this view, and the release root does not (that is its own founder-approved wiring PR, and
//  ReleaseRouteTableTests still fences the folders). Debug builds only.
//
#if DEBUG
import SwiftUI

/// The four tabs under the shell's bar: the journal tab is first home on the flow's answers, with its drawer
/// (`SampleFirstHomeTab`); the others are PC-1, GL-1 and YO-1 on their samples: the shell builds each page the first
/// time its tab is shown and keeps it; their sample models are made with the shell (YO-1's page model on first show).
/// First home's episode, once its sheet has gone down, is the shell's one mini player at the bottom (F274).
struct FirstRunShell: View {
    let flow: SampleFlowModel
    @State private var model = ShellModel(selection: .journal)
    @State private var goals = GoalsModel(data: SampleGoals())
    @State private var youData = SampleYou()
    @State private var youNavigator = YouNavigator()
    @State private var you: YouModel?

    var body: some View {
        ShellPage(model: model, miniPlayer: SampleFirstHomeTab.miniPlayer(flow: flow, shell: model)) { tab, context in
            switch tab {
            case .journal:
                AnyView(SampleFirstHomeTab(flow: flow, isShown: context.isShown))
            case .podcasts:
                AnyView(PodcastsLaunch(scenario: .rest))
            case .goals:
                AnyView(GoalsStack(model: goals, canOpen: SampleGoals.drawnDetails.contains))
            case .you:
                AnyView(YouStack(data: youData, navigator: youNavigator) { youRoot })
            }
        }
        .environment(\.playback, flow.firstHomePlayback)
    }

    @ViewBuilder private var youRoot: some View {
        if let you {
            YouPage(model: you, navigator: youNavigator)
        } else {
            RColor.backgroundCanvas
                .onAppear { you = YouModel(data: youData) }
        }
    }
}

/// ON-13 first home on the sample flow's answers, in the journal's drawer stack, exactly as the live root mounts it
/// (post-alpha item 7): the drawer button and the edge swipe open the drawer (JR-3, on the first day's empty list),
/// and its foot opens settings on the sample. Used by the core flow (`-Flow sample`) and the full demo (`-Flow demo`).
struct SampleFirstHomeTab: View {
    let flow: SampleFlowModel
    let isShown: Bool
    @State private var entries = SampleEntriesData(scenario: .empty)
    @State private var drawer: DrawerModel?
    @State private var path: [String] = []
    @State private var isOpen: Bool
    @State private var showsSettings = false
    /// F301a: the welcome card opens the You tab, as the live root's does.
    @Environment(\.shellSelectTab) private var selectTab

    /// `startsOpen`: the drawer is open from the first frame (tests and stills).
    init(flow: SampleFlowModel, isShown: Bool, startsOpen: Bool = false) {
        self.flow = flow
        self.isShown = isShown
        _isOpen = State(initialValue: startsOpen)
    }

    var body: some View {
        JournalDrawerStack(path: $path, isOpen: $isOpen) { onHomeIndicator in
            if let drawer {
                DrawerPage(model: drawer, onHomeIndicator: onHomeIndicator) { showsSettings = true }
            }
        } journal: {
            Self.firstHome(flow: flow, isShown: isShown, openYou: { selectTab(.you) }, openDrawer: { isOpen = true })
                .environment(\.journalData, flow.journalDay)
        } entry: { id in
            EntryScreen(id: id, data: entries, capabilities: EntryCapabilities(), back: {
                if !path.isEmpty {
                    path.removeLast()
                }
            })
        }
        .environment(\.entriesData, entries)
        .onAppear(perform: makeDrawer)
        .fullScreenCover(isPresented: $showsSettings) {
            SettingsStack(data: SampleSettings(), leave: { showsSettings = false })
                // a cover is its own presentation: it keeps its own sheet host
                .environment(\.rSheetHostAbove, false)
        }
    }

    /// First home on the flow, its drawer button opening the drawer it sits in front of.
    static func firstHome(
        flow: SampleFlowModel, isShown: Bool, openYou: (() -> Void)? = nil, openDrawer: @escaping () -> Void
    ) -> FirstHomePage {
        FirstHomePage(
            recap: flow.firstHomeRecap,
            celebrate: flow.arrivedHome,
            today: SampleJournalContent.today,
            openDrawer: openDrawer,
            openYou: openYou,
            makePlayer: { onCollapse in flow.makeFirstEpisodePlayer(onCollapse: onCollapse) },
            onDocked: { flow.firstHomeSheetDocked() },
            reopens: flow.firstHomeReopens,
            isShown: isShown
        )
    }

    private func makeDrawer() {
        guard drawer == nil else { return }
        let model = DrawerModel(data: entries, hereID: SampleEntriesData.hereID)
        model.onOpen = { row in path.append(row.id) }
        drawer = model
    }

    /// The shell's one mini player for first home's episode, once its sheet has gone down (F274); its body raises
    /// first home's sheet again (from any tab: it goes to the journal first). Nil before then, so the shell keeps no room for it.
    static func miniPlayer(flow: SampleFlowModel, shell: ShellModel) -> AnyView? {
        guard flow.firstHomeDocked, let playback = flow.firstHomePlayback,
              MiniPlayerContent.shows(item: playback.item, state: playback.state) else { return nil }
        return AnyView(LiveMiniPlayer(shell: shell, reopen: { shell.select(.journal); flow.reopenFirstHomeSheet() }))
    }
}
#endif
