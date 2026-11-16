//
//  FirstHomePage.swift
//  FH.home, ON-13 first home (Paper p-J-0 1FI8-0): JR-1's journal page on its first day (extended, not
//  forked: JournalPage draws the ready first episode, the welcome and the setup recap when given a
//  `FirstDay`), with the account opener supplied by the live root and the mic hidden (FH-Q5 A, JR-1's
//  default). The first episode's card opens the player sheet over the page and plays the episode from the
//  start (FH-Q3 A); collapsing it comes back here. The tab bar is the shell's (FH.home.b, waiting on the
//  founder's yes).
//  S.shell-bugs (post-alpha items 9 and 10, F274): the sheet rises through the nearest RSheetHost, which in the
//  shell is the shell's own host over the pages AND the tab bar, at the episode route's `.page` detent, so it
//  covers the bar as every other player sheet does (it used to be drawn inside the journal tab, under the bar's
//  row). A drag follows the finger and lets go into one continuous dismiss (the host's spring); the episode
//  keeps playing and docks into the one mini player at the bottom (`onDocked`), never a second one.
//
import SwiftUI

struct FirstHomePage: View {
    let recap: SetupRecap
    /// Pop the episode card once (the first time first home shows).
    var celebrate = false
    /// The local day for the journal, `YYYY-MM-DD`.
    let today: String
    var canPlay = true
    var openDrawer: (() -> Void)?
    /// What Retro learned, filled in by the live root once it is read.
    var learned = FirstDayLearned()
    /// The learned card opens the You tab.
    var openYou: (() -> Void)?
    /// Builds the player for the first episode each time the card is played.
    let makePlayer: (_ onCollapse: @escaping () -> Void) async -> PlayerSheetModel?
    /// The sheet went down with the episode still loaded: the host lets the bottom mini player show it (F274).
    var onDocked: () -> Void = {}
    /// Bumped by the host when its mini player asks for this sheet again (the sample shells, which have no
    /// episode route behind their mini player).
    var reopens = 0

    @State private var player: PlayerSheetModel?
    /// The last sheet's model, kept while the host slides it away, so the sheet goes down whole (an empty sheet
    /// sliding down, then the page, read as a flash: item 10).
    @State private var leaving: PlayerSheetModel?
    @State private var loading: Task<Void, Never>?
    /// Whether this page's tab is the one showing (a tab host passes it; alone, always shown).
    var isShown = true

    @Environment(\.playback) private var playback
    @Environment(\.rSheetHostAbove) private var hostAbove

    var journal: JournalPageContainer {
        JournalPageContainer(
            today: today,
            openDrawer: openDrawer,
            firstDay: FirstDay(recap: recap, celebrate: celebrate, play: openPlayer, learned: learned, openYou: openYou)
        )
    }

    /// The sheet's detent: the episode route's (F57), from the top safe area to the screen's bottom edge.
    static let sheetDetent = RSheetDetent.page

    var body: some View {
        hosted
            .onChange(of: reopens) { openPlayer() }
            // inside a tab host: leaving the journal tab collapses the player, so nothing plays on a hidden
            // tab and coming back finds first home, not a sheet mid-tease
            .onChange(of: isShown) { _, shown in
                if !shown {
                    closePlayer()
                }
            }
            .onDisappear { closePlayer() }
            .accessibilityIdentifier("screen.ON-13")
    }

    /// Inside the shell the request travels up to the shell's host (over the bar). Only a first home standing alone
    /// (the launcher) gets a host of its own; a pass-through one here would clear the mark for the journal's own
    /// host and keep the journal's sheets under the bar.
    @ViewBuilder private var hosted: some View {
        if hostAbove {
            requesting
        } else {
            RSheetHost { requesting }
        }
    }

    /// The journal with the sheet's request BESIDE it, not on it: a preference set on a view replaces the ones its
    /// subtree sent, so on the journal it would hide the journal's own sheets.
    private var requesting: some View {
        journal
            .background {
                Color.clear.rSheet(isPresented: sheetShown, detent: Self.sheetDetent) {
                    if let model = player ?? leaving {
                        PlayerSheet(model: model)
                            .playerPageTop()
                            .rMenuHost()
                    }
                }
            }
    }

    /// The host's binding: up while there is a player; the host setting it false (a drag past the line, a tap on
    /// the scrim) collapses the player, which hands the collapse back once.
    private var sheetShown: Binding<Bool> {
        Binding(get: { player != nil }, set: { shown in
            if !shown {
                player?.collapse()
                player = nil
            }
        })
    }

    func openPlayer() {
        guard canPlay, isShown, player == nil, loading == nil else { return }
        loading = Task { @MainActor in
            defer { loading = nil }
            let made = await makePlayer {
                player = nil
                onDocked()
            }
            guard !Task.isCancelled else {
                made?.collapse()
                playback?.pause()
                return
            }
            leaving = made
            player = made
        }
    }

    private func closePlayer() {
        let ownSheet = player != nil || loading != nil
        loading?.cancel()
        loading = nil
        player?.collapse()
        player = nil
        if Self.pausesOnClose(ownSheet: ownSheet) {
            playback?.pause()
        }
    }

    /// PC.live.mini: only the first-day sheet's own tease stops when it goes down. Hiding the tab with no sheet of
    /// its own up (an episode playing under the mini-player) never touches the shared player.
    static func pausesOnClose(ownSheet: Bool) -> Bool {
        ownSheet
    }
}
