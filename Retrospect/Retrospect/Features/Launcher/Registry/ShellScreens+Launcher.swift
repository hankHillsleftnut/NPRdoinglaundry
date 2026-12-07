//
//  ShellScreens+Launcher.swift
//  V2 lane 0 (plan-v2.md §3): the app shell (tab bar: journal, podcasts, goals, you; the drawer),
//  opened with `-Screen shell -State <state> -Data sample`. Dark: listed here and nowhere in the
//  release root; mounting the shell in the app is a founder-approved wiring PR.
//  `tabs`: journal selected, JR-1 on its full sample. Only tabs with a page are live; podcasts, goals
//  and you are drawn but inert until their lanes add PC-1, GL-1 and YO-1 here (one line each in
//  `pages`, plus a launch state that opens on that tab). The journal's drawer button opens the account
//  page on a sample sign-out flow, as the app root does until the drawer (JR-3) is built.
//  `miniPlayer` (G0b, test state): the same, with a sample episode loaded, so the mini-player floats 12
//  above the bar; tapping it opens the player sheet through the shell's host, over the tab bar (L0-14).
//  `sheet` (G0b, test state): the same with the player sheet already up, to see it cover the bar.
//  `page` (F57, test state): the player up as the episode route shows it, a page (`.page`) whose top edge sits
//  at the top safe area, below the Dynamic Island.
//  `journalMini` (JR.mini-overlap, test state): the journal mounted as the app mounts it (the navigation stack
//  and the drawer around it), with the mini-player up; `journalBriefMini` adds the brief's own mini-player.
//  `onePlayer` (F274, test state): all four tabs, the journal as batchB mounts it, on one sample player with nothing
//  loaded; the brief's play loads it and the shell's own bottom mini player (`LiveMiniPlayer`) shows it.
//  `journalEntryMini` pushes the real entry page with delete on, for full-row geometry and tap checks.
//  `firstHome`, `firstHomeMini` (phone batch 16 Nov, test states): all four tabs with first home on the journal tab,
//  mounted as the sample flow mounts it (drawer included); `firstHomeMini` has the first episode in the mini-player, so
//  the top card steps out (F299) and the player rests above the box (F308). `-DrawerOpen 1` opens the drawer at launch;
//  `-ShellPull 0.55` holds the strip that share of a page toward the next one, as a finger would mid-swipe (stills of F300, F306).
//
#if DEBUG
import SwiftUI

enum ShellScreens: ScreenGroup {
    static let name = "shell"
    static let screens: [LaunchableScreen] = [
        LaunchableScreen(id: "shell", states: ShellScenario.allCases.map(\.rawValue)) { arguments in
            AnyView(ShellLaunch(scenario: ShellScenario(rawValue: arguments.state) ?? .tabs))
        },
    ]
}

/// Which tab the shell opens on. Only tabs with a page get a state (a blank page is never a state).
enum ShellScenario: String, CaseIterable {
    case tabs
    case miniPlayer
    case sheet
    case page
    /// TABBAR.blend (test states, not shipped): PC-1 on its sample library in the shell, opened on
    /// podcasts, so a page that scrolls under the bar shows the blend; `blendPlayer` with the
    /// mini-player up on it. The podcasts lane wires PC-1 into the shipped states itself.
    case blend
    case blendPlayer
    case journalMini
    case journalBriefMini
    /// E.blur-steps (F144, test state, not shipped): all four tabs on their samples with the
    /// mini-player up, opened on podcasts, to film the bottom edge and the mini-player on every page.
    case everyPlayer
    /// Batch B (test state, not shipped): all four tabs on their samples, opened on the journal, which is
    /// mounted as the app mounts it with the real drawer (JR-3) on its sample: the B3-L1 turn, the swipe
    /// between pages, the topic break, the send motion and the brief's dock can all be filmed here.
    case batchB
    /// F274 (test state, not shipped): batchB on one sample player, nothing loaded; playing the brief hands it to the
    /// bottom mini player and the dock goes away.
    case onePlayer

    case journalEntryMini
    /// Phone batch 16 Nov (test states, not shipped): first home in the shell, without and with the mini-player.
    case firstHome
    case firstHomeMini

    var tab: RTab {
        switch self {
        case .tabs, .miniPlayer, .sheet, .page, .journalMini, .journalBriefMini, .batchB, .onePlayer, .journalEntryMini,
             .firstHome, .firstHomeMini: .journal
        case .blend, .blendPlayer, .everyPlayer: .podcasts
        }
    }

    /// The tabs with a page in this state (their lanes add theirs to `tabs`).
    var pages: Set<RTab> {
        switch self {
        case .tabs, .miniPlayer, .sheet, .page, .journalMini, .journalBriefMini, .journalEntryMini: [.journal]
        case .blend, .blendPlayer: [.journal, .podcasts]
        case .everyPlayer, .batchB, .onePlayer, .firstHome, .firstHomeMini: Set(RTab.allCases)
        }
    }
}

/// The shell on sample data: the tabs that have a page, and only those.
struct ShellLaunch: View {
    /// The tabs built so far (their lanes add theirs).
    static let pages: Set<RTab> = ShellScenario.tabs.pages

    @State private var model: ShellModel
    /// `onePlayer`: the one player the journal's brief and the shell's mini player share.
    @State private var playback = OnePlayerLaunchPlayback()
    /// `firstHome`, `firstHomeMini`: the sample flow standing on first home, kept nowhere.
    @State private var flow = SampleFlowModel(store: MemoryFlowStore(), start: .firstHome)
    let scenario: ShellScenario

    init(scenario: ShellScenario) {
        self.scenario = scenario
        _model = State(initialValue: ShellModel(selection: scenario.tab, available: scenario.pages))
    }

    var body: some View {
        ShellPage(model: model, miniPlayer: miniPlayer, heldPull: Self.heldPull) { tab, context in
            switch tab {
            case .journal where scenario == .firstHome || scenario == .firstHomeMini:
                AnyView(SampleFirstHomeTab(flow: flow, isShown: context.isShown, startsOpen: UserDefaults.standard.bool(forKey: "DrawerOpen")))
            case .journal where scenario == .onePlayer: AnyView(ShellDrawerJournalLaunch(briefAudio: true))
            case .journal where scenario == .journalMini || scenario == .everyPlayer: AnyView(ShellMountedJournalLaunch(briefMini: false))
            case .journal where scenario == .journalBriefMini: AnyView(ShellMountedJournalLaunch(briefMini: true))
            case .journal where scenario == .batchB: AnyView(ShellDrawerJournalLaunch())
            case .journal where scenario == .journalEntryMini: AnyView(ShellMountedJournalLaunch(briefMini: false, opensEntry: true))
            case .journal: AnyView(ShellJournalLaunch())
            // the blend test state only; otherwise not built yet (inert in the bar): the podcasts lane adds PC-1
            // `-PodcastsMany YES` (V1, test state): the long library, so rows sit under the foot when it opens
            case .podcasts where scenario.pages.contains(.podcasts):
                AnyView(PodcastsLaunch(scenario: UserDefaults.standard.bool(forKey: "PodcastsMany") ? .many : .rest))
            case .goals where scenario.pages.contains(.goals): AnyView(ShellGoalsLaunch())
            case .you where scenario.pages.contains(.you): AnyView(ShellYouLaunch())
            // not built yet (inert in the bar): their lanes add PC-1, GL-1 and YO-1 here
            case .podcasts, .goals, .you: nil
            }
        }
        .environment(\.playback, scenario == .onePlayer ? playback : nil)
    }

    /// `-ShellPull <share>`: the strip held this share of a page toward the next page.
    private static var heldPull: CGFloat {
        -CGFloat(UserDefaults.standard.double(forKey: "ShellPull"))
    }

    private var miniPlayer: AnyView? {
        switch scenario {
        case .firstHome: nil
        case .firstHomeMini: AnyView(ShellFirstEpisodeMiniLaunch())
        case .onePlayer:
            NowPlayingSurface.isNowPlaying(item: playback.item, state: playback.state) ? AnyView(LiveMiniPlayer(shell: model)) : nil
        case .tabs, .blend, .batchB: nil
        case .miniPlayer, .blendPlayer, .journalMini, .journalBriefMini, .everyPlayer: AnyView(ShellMiniPlayerLaunch(playerShown: false))
        case .journalEntryMini: AnyView(
                ShellMiniPlayerLaunch(playerShown: false)
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("shell.entryMiniPlayer")
            )
        case .sheet: AnyView(ShellMiniPlayerLaunch(playerShown: true))
        case .page: AnyView(ShellMiniPlayerLaunch(playerShown: true, detent: .page))
        }
    }
}

/// JR-1 on its full sample, with the drawer button doing what it does in the app today: it opens the
/// account page (here on a sample sign-out flow, which sends nothing anywhere).
private struct ShellJournalLaunch: View {
    @State private var data = SampleJournalData(scenario: .full)
    @State private var accountShown = false
    @State private var signOut = SampleSignOutFlow(unsent: 0)
    @State private var reportSender = SampleReportSender(scenario: .online)

    var body: some View {
        JournalPageContainer(today: SampleJournalContent.today, openDrawer: { accountShown = true })
            .environment(\.journalData, data)
            .fullScreenCover(isPresented: $accountShown) {
                let data = SampleSettings()
                AccountSettingsPage(plan: data.plan, flow: signOut, deletion: .sample(), back: { accountShown = false })
                    .environment(\.reportSender, reportSender)
                    // a cover is a new presentation: the account page keeps its own sheet host
                    .environment(\.rSheetHostAbove, false)
            }
    }
}

/// GL-1 on its sample, as a page of the shell (no bar of its own).
private struct ShellGoalsLaunch: View {
    @State private var model = GoalsModel(data: SampleGoals())

    var body: some View {
        GoalsPage(model: model)
    }
}

/// YO-1 on its sample, as a page of the shell (no bar of its own).
private struct ShellYouLaunch: View {
    @State private var navigator = YouNavigator()
    @State private var model = YouModel(data: SampleYou(), nodeRefs: ["maya": SampleYou.priya.ref])

    var body: some View {
        YouPage(model: model, navigator: navigator)
    }
}

/// JR-1 on its full sample in the stack `LiveJournalRoot` mounts it in.
private struct ShellMountedJournalLaunch: View {
    let opensEntry: Bool
    @State private var data = SampleJournalData(scenario: .full)
    @State private var entries = SampleEntriesData(scenario: .rest)
    @State private var path: [String] = []
    @State private var isOpen = false
    @State private var shapes: BriefMiniLaunchStore?

    init(briefMini: Bool, opensEntry: Bool = false) {
        self.opensEntry = opensEntry
        _shapes = State(initialValue: briefMini ? BriefMiniLaunchStore() : nil)
        _path = State(initialValue: opensEntry ? [SampleEntries.hereID] : [])
    }

    var body: some View {
        JournalDrawerStack(path: $path, isOpen: $isOpen) { _ in
            RColor.backgroundUnderlay
        } journal: {
            JournalPageContainer(today: SampleJournalContent.today, openDrawer: { isOpen = true })
                .environment(\.journalData, data)
                .environment(\.briefShapes, shapes)
        } entry: { id in
            if opensEntry {
                EntryScreen(id: id, data: entries, capabilities: EntryCapabilities(delete: true), back: { path.removeLast() })
            }
        }
    }
}

/// Batch B: JR-1 on its full sample with the real drawer (JR-3) on its own sample, in the stack
/// `LiveJournalRoot` mounts it in. `-DrawerOpen 1` opens it at launch (stills of the open drawer).
private struct ShellDrawerJournalLaunch: View {
    @State private var data: SampleJournalData
    init(briefAudio: Bool = false) {
        let data = SampleJournalData(scenario: .full)
        if briefAudio {
            data.briefAudio = .init(url: URL(fileURLWithPath: "/dev/null"), expiresAt: .distantFuture, durationSeconds: 130)
        }
        _data = State(initialValue: data)
    }

    @State private var drawer = DrawerModel(data: SampleEntriesData(scenario: .rest), hereID: SampleEntriesData.hereID)
    @State private var path: [String] = []
    @State private var isOpen = UserDefaults.standard.bool(forKey: "DrawerOpen")

    var body: some View {
        JournalDrawerStack(path: $path, isOpen: $isOpen) { onHomeIndicator in
            DrawerPage(model: drawer, onHomeIndicator: onHomeIndicator) {}
        } journal: {
            JournalPageContainer(today: SampleJournalContent.today, openDrawer: { isOpen = true })
                .environment(\.journalData, data)
        } entry: { _ in
            EmptyView()
        }
    }
}

/// A sample episode loaded: the mini-player over the bar; its body opens the player sheet (through the
/// shell's host, so the sheet covers the bar) and its well pauses and plays.
private struct ShellMiniPlayerLaunch: View {
    @State private var playing = true
    @State private var playerShown: Bool
    let detent: RSheetDetent

    init(playerShown: Bool, detent: RSheetDetent = .full) {
        _playerShown = State(initialValue: playerShown)
        self.detent = detent
    }

    var body: some View {
        RMiniPlayer(
            title: "the week you stopped rushing",
            subline: "chapter 2 · the standup · 8 min left",
            artwork: RArtworkRecipes.weekly,
            phase: playing ? .playing : .paused,
            progress: 0.34,
            open: { playerShown = true },
            well: { playing.toggle() }
        )
        .rSheet(isPresented: $playerShown, detent: detent) {
            if detent == .page {
                ShellPlayerLaunch { playerShown = false }
                    .playerPageTop()
            } else {
                ShellPlayerLaunch { playerShown = false }
            }
        }
    }
}

/// `firstHomeMini`: first home's episode in the mini-player, as it rests once its sheet has gone down.
private struct ShellFirstEpisodeMiniLaunch: View {
    @State private var playing = false

    var body: some View {
        RMiniPlayer(
            title: "the week you started",
            subline: "1 min left",
            artwork: RArtworkRecipes.weekly,
            phase: playing ? .playing : .paused,
            progress: 0.34,
            open: {},
            well: { playing.toggle() }
        )
    }
}

/// F274's film: one sample player that starts empty (`SamplePlayback` always starts loaded); a load builds the sample
/// on the item asked for, so the brief's play goes buffering, then playing, on the sample's clock.
@MainActor @Observable
final class OnePlayerLaunchPlayback: Flows.Playback {
    private var inner: SamplePlayback?

    var item: Flows.PlaybackItem? {
        inner?.item
    }

    var state: Flows.PlaybackState {
        inner?.state ?? .idle
    }

    var position: Double {
        inner?.position ?? 0
    }

    var duration: Double? {
        inner?.duration
    }

    var buffered: Double? {
        inner?.buffered
    }

    var currentPart: Int? {
        inner?.currentPart
    }

    var rate: Double {
        get { inner?.rate ?? 1 }
        set { inner?.rate = newValue }
    }

    func load(_ item: Flows.PlaybackItem) async {
        let sample = inner ?? SamplePlayback(scenario: .briefPaused, clock: ContinuousClock())
        inner = sample
        await sample.load(item)
    }

    func play() { inner?.play() }
    func pause() { inner?.pause() }
    func seek(to seconds: Double) { inner?.seek(to: seconds) }
    func skip(by seconds: Double) { inner?.skip(by: seconds) }
}

/// The player sheet on the sample episode, its model kept for as long as the sheet is up.
private struct ShellPlayerLaunch: View {
    @State private var model: PlayerSheetModel

    init(collapse: @escaping () -> Void) {
        _model = State(initialValue: PlayerSheetModel(
            playback: SamplePlayback(scenario: .teaseStill, clock: ContinuousClock()),
            transcript: SampleTranscript.tease,
            onCollapse: collapse
        ))
    }

    var body: some View {
        PlayerSheet(model: model)
    }
}

#Preview("shell · tabs") { ShellLaunch(scenario: .tabs) }
#Preview("shell · mini-player") { ShellLaunch(scenario: .miniPlayer) }
#Preview("shell · sheet over the bar") { ShellLaunch(scenario: .sheet) }
#endif
