//
//  FirstHomePage.swift
//  FH.home, ON-13 first home (Paper p-J-0 1FI8-0): JR-1's journal page on its first day (extended, not
//  forked: JournalPage draws the ready first episode, the welcome and the setup recap when given a
//  `FirstDay`), with the account opener supplied by the live root and the mic hidden (FH-Q5 A, JR-1's
//  default). The first episode's card opens the player sheet over the page and plays the episode from the
//  start (FH-Q3 A); collapsing it comes back here. The tab bar is the shell's (FH.home.b, waiting on the
//  founder's yes).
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

    @State private var player: PlayerSheetModel?
    @State private var loading: Task<Void, Never>?
    /// Whether this page's tab is the one showing (a tab host passes it; alone, always shown).
    var isShown = true

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.playback) private var playback

    var journal: JournalPageContainer {
        JournalPageContainer(
            today: today,
            openDrawer: openDrawer,
            firstDay: FirstDay(recap: recap, celebrate: celebrate, play: openPlayer, learned: learned, openYou: openYou)
        )
    }

    var body: some View {
        ZStack {
            journal
                .accessibilityHidden(player != nil)
            if let player {
                PlayerSheetScreen {
                    PlayerSheet(model: player)
                }
                .transition(reduceMotion ? .opacity : .move(edge: .bottom))
                .zIndex(1)
            }
        }
        .animation(reduceMotion ? RMotion.standard(RNumber.motionDurationFast) : RMotion.sheet, value: player != nil)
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

    func openPlayer() {
        guard canPlay, isShown, player == nil, loading == nil else { return }
        loading = Task { @MainActor in
            defer { loading = nil }
            let made = await makePlayer { player = nil }
            guard !Task.isCancelled else {
                made?.collapse()
                playback?.pause()
                return
            }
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
