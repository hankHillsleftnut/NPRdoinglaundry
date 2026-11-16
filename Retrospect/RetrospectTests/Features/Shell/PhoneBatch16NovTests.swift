//
//  PhoneBatch16NovTests.swift
//  The phone batch of 16 Nov (F297 to F308): the rules behind what the founder asked for on his phone, pure, so each
//  is pinned without rendering. The laid-out order (mini-player, box, tabs) is in ShellMiniPlayerLayoutTests.
//
import CoreGraphics
@testable import Retrospect
import SwiftUI
import Testing

@MainActor
struct PhoneBatch16NovTests {
    private func turn(_ selection: RTab, pull: CGFloat, width: CGFloat) -> ShellSwipeRule.Turn {
        ShellSwipeRule.Turn(selection: selection, strip: RTab.allCases, pull: pull, width: width)
    }

    // MARK: - F299

    @Test("F299: with a mini player there is no top \"your first episode is ready\" card; without one there is")
    func firstEpisodeCardStepsOut() {
        #expect(NowPlayingSurface.firstEpisodeCardShows(miniPlayer: false))
        #expect(!NowPlayingSurface.firstEpisodeCardShows(miniPlayer: true))
    }

    @Test("F299: the journal's mini player is up when something plays and first home isn't holding it; the keyboard doesn't count")
    func journalMiniPlayer() {
        #expect(NowPlayingSurface.journalShows(nowPlaying: true, firstHomeShowing: false))
        #expect(!NowPlayingSurface.journalShows(nowPlaying: false, firstHomeShowing: false))
        // first home's own sheet hasn't gone down yet: the card is still the one surface
        #expect(!NowPlayingSurface.journalShows(nowPlaying: true, firstHomeShowing: true))
        // never the card and the mini player at once, and never neither while something plays past the hold
        for nowPlaying in [true, false] {
            for hold in [true, false] {
                let mini = NowPlayingSurface.journalShows(nowPlaying: nowPlaying, firstHomeShowing: hold)
                let bottom = NowPlayingSurface.bottomShows(nowPlaying: nowPlaying, keyboardUp: false, selection: .journal, firstHomeShowing: hold)
                #expect(mini == bottom, "the card's rule and the shell's mini player disagree")
                #expect(NowPlayingSurface.firstEpisodeCardShows(miniPlayer: mini) != bottom)
            }
        }
    }

    // MARK: - F301a

    @Test("F301a: the welcome card opens You, in the sample flow as on the live root")
    func welcomeCardOpensYou() {
        var opened = 0
        let flow = SampleFlowModel(store: MemoryFlowStore(), start: .firstHome)
        let page = SampleFirstHomeTab.firstHome(flow: flow, isShown: true, openYou: { opened += 1 }, openDrawer: {})
        page.journal.firstDay?.openYou?()
        #expect(opened == 1)
        // the card itself carries the action it is given
        let card = SetupRecapCard(name: "sam", learned: FirstDayLearned(), openYou: { opened += 1 })
        card.openYou?()
        #expect(opened == 2)
    }

    @Test("F301a: a page asking the shell for You selects it")
    func shellSelectsYou() {
        let model = ShellModel(selection: .journal)
        #expect(ShellTabFade.tap(.you, selection: model.selection, fading: false, available: model.available, reduceMotion: true) == .select)
        #expect(ShellTabFade.tap(.you, selection: model.selection, fading: false, available: model.available, reduceMotion: false) == .start)
        model.select(.you)
        #expect(model.selection == .you)
    }

    // MARK: - F297, F298

    @Test("F297: the pointer stands on the thread's foot and stops just short of the box")
    func pointerRestsAboveTheBox() {
        // an empty first day: at the box; once the day has rows it follows the last row instead
        #expect(JournalPage.pointerAtTheBox(rows: 0, failed: false, loading: false))
        #expect(!JournalPage.pointerAtTheBox(rows: 2, failed: false, loading: false))
        #expect(!JournalPage.pointerAtTheBox(rows: 0, failed: true, loading: false))
        #expect(!JournalPage.pointerAtTheBox(rows: 0, failed: false, loading: true))
        #expect(FirstDayPointer.restGap > 0)
        #expect(FirstDayPointer.restGap <= RDimension.space3, "the pointer isn't close to the box")
    }

    // MARK: - F300, F306

    @Test("F300: the bar's highlight is the page mostly on screen")
    func highlightFollowsThePage() {
        let width: CGFloat = 402
        #expect(turn(.journal, pull: 0, width: width).shown == .journal)
        // under half a page toward podcasts: still the journal
        #expect(turn(.journal, pull: -180, width: width).shown == .journal)
        // past half: podcasts, though the selection hasn't changed yet (the founder's screenshot)
        #expect(turn(.journal, pull: -240, width: width).shown == .podcasts)
        // after the release the selection is podcasts and the pull is what is left: still podcasts
        #expect(turn(.podcasts, pull: 162, width: width).shown == .podcasts)
        // back the other way
        #expect(turn(.podcasts, pull: 240, width: width).shown == .journal)
        // held to the strip at either end, and safe before the width is known
        #expect(turn(.journal, pull: 400, width: width).shown == .journal)
        #expect(turn(.you, pull: -400, width: width).shown == .you)
        #expect(turn(.goals, pull: -300, width: 0).shown == .goals)
    }

    @Test("F306: in a swipe between pages the journal has no corner of its own; in the drawer's turn it keeps the display's")
    func oneCornerTreatment() {
        #expect(DrawerTurn.corner(display: 62, depth: 1, flat: true) == 0)
        #expect(DrawerTurn.corner(display: 62, depth: 0.94, flat: true) == 0)
        #expect(DrawerTurn.corner(display: 62, depth: 1) == 62)
        #expect(abs(DrawerTurn.corner(display: 62, depth: 0.94) * 0.94 - 62) < 0.001)
    }

    // MARK: - F305, F308

    @Test("F308: the mini player rests above the journal's box on the journal, and above the bar elsewhere")
    func miniPlayerRests() {
        let lift: (RTab) -> CGFloat = { $0 == .journal ? 72 : 0 }
        #expect(turn(.journal, pull: 0, width: 402).lift(rest: .journal, of: lift) == 72)
        #expect(turn(.podcasts, pull: 0, width: 402).lift(rest: .podcasts, of: lift) == 0)
        // a tap's cross-fade: the selection has changed, the player is still where it rested
        #expect(turn(.podcasts, pull: 0, width: 402).lift(rest: .journal, of: lift) == 72)
    }

    @Test("F308: a swipe carries the mini player from one rest to the other with the finger, with no jump at the release")
    func miniPlayerFollowsTheSwipe() {
        let lift: (RTab) -> CGFloat = { $0 == .journal ? 72 : 0 }
        let half = turn(.journal, pull: -201, width: 402).lift(rest: .journal, of: lift)
        #expect(abs(half - 36) < 0.001)
        // the release: podcasts is selected and the pull is the rest of the way; the player hasn't moved
        let released = turn(.podcasts, pull: 201, width: 402).lift(rest: .podcasts, of: lift)
        #expect(abs(released - half) < 0.001)
        // between two pages that rest alike it doesn't move
        #expect(turn(.podcasts, pull: -150, width: 402).lift(rest: .podcasts, of: lift) == 0)
        // past the first page there is nothing to go toward
        #expect(turn(.journal, pull: 40, width: 402).lift(rest: .journal, of: lift) == 72)
    }

    @Test("F308: an entry pushed over the journal takes the lift away: the player rests above the bar again")
    func entryTakesTheLift() {
        #expect(ShellSwipeRule.journalLift(box: 72, entryPushed: false) == 72)
        #expect(ShellSwipeRule.journalLift(box: 72, entryPushed: true) == 0)
    }

    @Test("F308: the pages end above the mini player only while it shows")
    func room() {
        #expect(ShellPage.miniPlayerRoom(showing: true, height: 64) == 64 + RDimension.space3)
        #expect(ShellPage.miniPlayerRoom(showing: false, height: 64) == 0)
    }

    @Test("F305: the mini player turns with the journal page about the screen's centre, so it stays on the page")
    func ridesTheTurn() {
        // a 148-tall slot whose bottom edge is 355 below the screen's centre: the centre is 207 above its top
        let anchor = ShellDrawerRide.anchor(height: 148, centreAbove: 355)
        #expect(anchor.x == 0.5)
        #expect(abs(anchor.y * 148 - (148 - 355)) < 0.001)
        #expect(ShellDrawerRide.anchor(height: 0, centreAbove: 355) == .center)
    }

    // MARK: - F301b

    @Test("F301b: in light the edge's material only blurs, so plain canvas under it stays canvas (no grey band)")
    func edgeOnlyBlurs() {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 200, height: 100))
        window.overrideUserInterfaceStyle = .light
        let view = RPlainBlurView(effect: UIBlurEffect(style: RBlurStepView.material(for: .light)))
        view.frame = window.bounds
        window.addSubview(view)
        window.isHidden = false
        view.layoutIfNeeded()
        defer { window.isHidden = true }
        if let backdrop = view.subviews.first?.layer, RPlainBlurView.keepOnlyBlur(backdrop) {
            #expect(RPlainBlurView.filterNames(backdrop) == [RPlainBlurView.blurFilter])
        }
        // a layer with no blur to keep is left alone
        let plain = CALayer()
        #expect(!RPlainBlurView.keepOnlyBlur(plain))
        #expect(plain.filters == nil)
    }

    @Test("F301b, F307: every tab page's bottom edge is the one shell edge, on the one canvas")
    func oneEdgeOneCanvas() {
        #expect(RProgressiveBlurStyle.pageBottom().tint?.end == RColor.backgroundCanvas)
        #expect(RProgressiveBlurStyle.pageBottom() == RProgressiveBlurStyle.tabBarBlend)
        #expect(RProgressiveBlurStyle.tabBarBlend.anchorsToScreen)
    }

    // MARK: - F302

    @Test("F302: in the shell the drawer's settings row is the shell's, at the very bottom; outside it the page keeps it")
    func settingsAtTheBottom() {
        #expect(DrawerPage.footInShell(barRoom: 82))
        #expect(!DrawerPage.footInShell(barRoom: 0))
        // the list keeps only the fade's room when the row is in the bar's room
        #expect(DrawerPage.listFoot(inShell: true) == RDimension.space12)
        #expect(DrawerPage.listFoot(inShell: false) == RDimension.space16 + RDimension.space12)
    }

    @Test("F302: the row takes a finger only once the drawer is fully open")
    func settingsTakesTouchesOpen() {
        let open = ShellDrawerFoot(offset: 328, travel: 328, depth: 1, corner: 62)
        let turning = ShellDrawerFoot(offset: 164, travel: 328, depth: 0.94, corner: 62)
        let closed = ShellDrawerFoot(offset: 0, travel: 328, depth: 1, corner: 62)
        #expect(ShellDrawerFootRowLayer.takesTouches(open))
        #expect(!ShellDrawerFootRowLayer.takesTouches(turning))
        #expect(!ShellDrawerFootRowLayer.takesTouches(closed))
        #expect(!ShellDrawerFootRowLayer.takesTouches(ShellDrawerFoot(offset: 0, travel: 0, depth: 1, corner: 62)))
    }

    @Test("F302: one row is one request, whatever closure it carries")
    func settingsRowIsStable() {
        #expect(ShellDrawerFootRow(version: "v1.0", open: {}) == ShellDrawerFootRow(version: "v1.0", open: {}))
        #expect(ShellDrawerFootRow(version: "v1.0", open: {}) != ShellDrawerFootRow(version: "v1.1", open: {}))
    }
}
