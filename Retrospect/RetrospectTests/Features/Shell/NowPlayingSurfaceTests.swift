//
//  NowPlayingSurfaceTests.swift
//  F274: exactly one now-playing surface, the mini player at the bottom. "I hope we don't have an experience where
//  there are 2 mini players, one at the top, one at the bottom." These fail if two can show at once.
//
import Foundation
@testable import Retrospect
import Testing

@MainActor
struct NowPlayingSurfaceTests {
    private static let shapes: [Flows.BriefShape] = [.big, .compact, .mini, .done]

    /// One moment: the brief's shape and dock, what the player holds, the keyboard, the tab and first home.
    @MainActor
    private struct Moment: CustomStringConvertible {
        let shape: Flows.BriefShape
        let docked: Bool
        let briefHeld: Bool
        let nowPlaying: Bool
        let keyboardUp: Bool
        let selection: RTab
        let firstHome: Bool

        nonisolated var description: String {
            "\(shape) docked \(docked) brief \(briefHeld) playing \(nowPlaying) keyboard \(keyboardUp) \(selection) first home \(firstHome)"
        }

        /// Player-shaped things on screen: the shell's bottom mini player, the journal's docked or resume bar (only on
        /// the journal tab), and first home's episode card in the brief's place (F58, the journal tab's one player then).
        var surfaces: Int {
            let bottom = NowPlayingSurface.bottomShows(
                nowPlaying: nowPlaying, keyboardUp: keyboardUp, selection: selection, firstHomeShowing: firstHome
            )
            let onJournal = selection == .journal
            let top = onJournal && (firstHome || NowPlayingSurface.briefSlot(
                shape: shape, docked: docked, briefHeld: briefHeld, nowPlaying: nowPlaying
            ).isPlayerShaped)
            return (bottom ? 1 : 0) + (top ? 1 : 0)
        }
    }

    @Test("never two: every shape, dock, hold, keyboard, tab and first home")
    func neverTwo() {
        var moments: [Moment] = []
        for shape in Self.shapes {
            for docked in [false, true] {
                for (briefHeld, nowPlaying) in [(false, false), (false, true), (true, true)] {
                    for keyboardUp in [false, true] {
                        for selection in [RTab.journal, .podcasts, .you] {
                            for firstHome in [false, true] {
                                moments.append(Moment(
                                    shape: shape, docked: docked, briefHeld: briefHeld, nowPlaying: nowPlaying,
                                    keyboardUp: keyboardUp, selection: selection, firstHome: firstHome
                                ))
                            }
                        }
                    }
                }
            }
        }
        for moment in moments {
            #expect(moment.surfaces <= 1, "two now-playing surfaces: \(moment)")
        }
    }

    @Test("the brief held by the player is the bottom mini player; its slot is empty, docked or not")
    func briefHandsOver() {
        for shape in Self.shapes {
            for docked in [false, true] {
                #expect(NowPlayingSurface.briefSlot(shape: shape, docked: docked, briefHeld: true, nowPlaying: true) == .none)
            }
        }
        let brief = Flows.PlaybackItem(id: "b", kind: .brief, title: "today's brief", parts: [], durationSeconds: 130)
        for state in [Flows.PlaybackState.buffering, .playing, .paused, .failed(Flows.Failure(.network)), .offline] {
            #expect(LiveShellRoot.showsMiniPlayer(item: brief, state: state))
        }
        // a brief that played to its end leaves the bottom; an ended episode stays
        #expect(!LiveShellRoot.showsMiniPlayer(item: brief, state: .ended))
        let episode = Flows.PlaybackItem(id: "e", kind: .episode, title: "the week", parts: [], durationSeconds: 690)
        #expect(LiveShellRoot.showsMiniPlayer(item: episode, state: .ended))
        #expect(!LiveShellRoot.showsMiniPlayer(item: brief, state: .idle))
        #expect(!LiveShellRoot.showsMiniPlayer(item: nil, state: .playing))
    }

    @Test("nothing playing: the dock and the resume bar are as they were (change 55)")
    func nothingPlayingKeepsTheDock() {
        #expect(NowPlayingSurface.briefSlot(shape: .big, docked: false, briefHeld: false, nowPlaying: false) == .card(docked: false))
        #expect(NowPlayingSurface.briefSlot(shape: .big, docked: true, briefHeld: false, nowPlaying: false) == .card(docked: true))
        #expect(NowPlayingSurface.briefSlot(shape: .mini, docked: true, briefHeld: false, nowPlaying: false) == .resume)
        // an episode at the bottom: the big card stays, nothing player-shaped joins it
        #expect(NowPlayingSurface.briefSlot(shape: .big, docked: false, briefHeld: false, nowPlaying: true) == .card(docked: false))
        #expect(NowPlayingSurface.briefSlot(shape: .compact, docked: true, briefHeld: false, nowPlaying: true) == .none)
    }

    // MARK: - The journal's model, on a player

    private func journal() -> (JournalViewModel, ScriptedPlayback) {
        let data = ScriptedJournalData(entries: [])
        data.brief = .loaded(.ready(JournalBriefPlayTests.brief))
        let player = ScriptedPlayback()
        let model = JournalViewModel(data: data, today: SampleJournalContent.today)
        model.playback = player
        model.threadFits = false
        model.collapsed = true
        return (model, player)
    }

    @Test("docked, play: the dock leaves; it stays gone paused, typing, and scrolled back down")
    func playDocked() async {
        let (model, player) = journal()
        #expect(model.briefSlot == .card(docked: true))
        await model.play()
        player.state = .playing
        model.notePlayback()
        #expect(model.nowPlaying)
        #expect(model.briefSlot == .none)
        #expect(LiveShellRoot.showsMiniPlayer(item: player.item, state: player.state))
        player.state = .paused
        model.notePlayback()
        #expect(model.briefSlot == .none)
        model.draft = "on the walk home"
        #expect(model.briefSlot == .none)
        model.draft = ""
        model.collapsed = false
        #expect(model.briefSlot == .none)
        // played to the end: the bottom mini player steps aside and the card is back in its slot
        model.collapsed = true
        player.state = .ended
        model.notePlayback()
        #expect(!model.nowPlaying)
        #expect(!LiveShellRoot.showsMiniPlayer(item: player.item, state: player.state))
        #expect(model.briefSlot == .card(docked: true))
    }

    @Test("an episode at the bottom: the brief never docks into a second bar")
    func episodeAtTheBottom() {
        let (model, player) = journal()
        player.item = Flows.PlaybackItem(id: "e", kind: .episode, title: "the week", parts: [], durationSeconds: 690)
        player.state = .playing
        #expect(model.briefSlot == .none)
        model.collapsed = false
        #expect(model.briefSlot == .card(docked: false))
    }

    // MARK: - The views read the one answer

    private static func source(_ path: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
    }

    @Test("the journal draws its slot from briefSlot and the shell its mini from bottomShows")
    func viewsReadTheOneAnswer() throws {
        let page = try Self.source("Retrospect/Features/Journal/JournalPage/JournalPage.swift")
        #expect(page.contains("switch model.briefSlot"))
        #expect(!page.contains("switch model.shape"))
        #expect(!page.contains("collapsed: model.briefCollapsed"))
        let shell = try Self.source("Retrospect/Features/Shell/ShellPage.swift")
        #expect(shell.contains("NowPlayingSurface.bottomShows("))
        let mini = try Self.source("Retrospect/Features/Shell/LiveMiniPlayer.swift")
        #expect(mini.contains("NowPlayingSurface.isNowPlaying("))
    }
}
