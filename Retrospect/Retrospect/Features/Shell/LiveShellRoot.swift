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
                // PW.everyone: the plans rise over the journal when a message the person sent needs one for its reply
                AnyView(LiveJournalRoot(celebrate: celebrate).plansSheet(for: .reply, paywall: platform.person?.paywall))
            case .podcasts:
                AnyView(LivePodcastsTab())
            case .goals:
                AnyView(LiveGoalsRoot())
            case .you:
                AnyView(LiveYouRoot().plansSheet(for: .asking, paywall: platform.person?.paywall))
            case let .empty(tab):
                AnyView(EmptyTabPage(tab: tab))
            }
        }
        // the person's library and the one player, for the episode sheet and the mini-player (PC.live.tab, PC.live.mini)
        .environment(\.podcastsData, platform.person?.podcastsData)
        .environment(\.playback, platform.playback)
        .environment(\.planGate, platform.person?.planGate)
        // F382: the cue as an episode's session starts (the player opens, or it plays from a tap) and as it leaves the
        // player. A leaf of its own: this body never reads the sheet, so a sheet rising does not rebuild the shell
        .background { SessionSoundsProbe(model: model, playback: platform.playback) }
        // L-live: the capture slip while a thought is taken down (the system hides our Live Activity in the app)
        .overlay(alignment: .top) { CaptureStrip() }
        // L-live: links from the Live Activities, the Control and the shortcuts wait in the router until the shell is up
        .onChange(of: platform.router.pending, initial: true) { _, pending in
            guard let pending, Self.acts(on: pending) else { return }
            _ = platform.router.consume()
            act(on: pending)
        }
        .task {
            connectCapture()
            await Platform.Capture.Controller.shared.flushPending()
            // F272: the Action button and the Control record in the background, where iOS can't ask for the
            // mic, so the first home (straight after onboarding) asks once if nothing was asked yet
            await Platform.Capture.Controller.shared.askForMicOnce()
            // a session ticket whose window is over ends now (F280 row 12)
            await Platform.Capture.SessionTickets.endExpired()
        }
    }

    /// The destinations the shell acts on itself (L-live); the rest stay pending for their owners.
    static func acts(on destination: Routing.Destination) -> Bool {
        switch destination {
        case .startRecording, .stopRecording, .episode, .entry: true
        default: false
        }
    }

    private func act(on destination: Routing.Destination) {
        switch destination {
        case .startRecording:
            Task { try? await Platform.Capture.Controller.shared.begin(.inApp) }
        case .stopRecording:
            Task { await Platform.Capture.Controller.shared.finish() }
        case let .episode(id):
            // a session ticket's tap: the episode, over the shell (change 55's dock is batch B's)
            model.present(.episode(id: id))
        case .entry:
            // a filed thought's tap: the journal, where the entry now is
            model.select(.journal)
        default:
            break
        }
    }

    /// The journal takes finished recordings; the session ticket's play and pause reach the one player.
    private func connectCapture() {
        Platform.Capture.Controller.shared.deliver = { [platform] note in
            guard let journal = platform.journalData else { return false }
            await journal.sendVoice(note)
            return true
        }
        SessionBridge.toggle = { [platform] episodeID in
            guard let playback = platform.playback else { return }
            if playback.item?.id == episodeID {
                if playback.state == .playing {
                    playback.pause()
                } else {
                    playback.play()
                }
            } else if let podcasts = platform.person?.podcastsData, case let .success(episode) = await podcasts.episode(id: episodeID) {
                // play from the ticket: the episode starts in place, the app stays where it is (F280 row 15)
                await playback.load(Flows.PlaybackItem(
                    id: episode.id, kind: .episode, title: episode.title,
                    parts: episode.chapters.map { Flows.PlaybackItem.Part(id: $0.index, title: $0.title, text: "", startSeconds: $0.startSeconds) },
                    durationSeconds: episode.durationSeconds
                ))
                playback.play()
            }
            await Platform.Capture.SessionTickets.follow(playback: playback, episodeID: episodeID)
        }
    }

    /// Nil when there is nothing to show: the shell's own transition and padding rules then apply.
    private var miniPlayer: AnyView? {
        guard Self.showsMiniPlayer(item: platform.playback?.item, state: platform.playback?.state ?? .idle) else { return nil }
        return AnyView(LiveMiniPlayer(shell: model))
    }
}
