//
//  PodcastsPage.swift
//  V2.podcasts.a · PC-1 podcasts (Paper p-J-0 1FSA-0, approved 21 Oct): the tab page's inky title
//  bar (c:top-bar/title/rest 1FUX-0, nothing either side), then one scroll (1FTW-0: 24 margins, 12
//  from the bar, 32 between groups): this week's hero, and "earlier" over two columns of squares,
//  12 apart. Where the scroll meets the bottom it dissolves through the tab edge's progressive blur
//  (screen-rules 17; Paper's blurred copy 1FSW-0 is how Paper fakes it and is not built). At
//  accessibility sizes the squares go one to a row.
//  States Paper doesn't draw (loading, empty, error, offline) are debug-only scenarios
//  (`Debug/PodcastsUndrawnStates.swift`, founder 27 Oct: state screens live in the sandbox).
//  Dark: reachable only from the launcher; the tab bar is the shell's, mounted by a wiring PR.
//
import SwiftUI

struct PodcastsPage: View {
    let model: PodcastsModel

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.appRouter) private var router
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// F548: how far the title has gone small as the content scrolls under the bar (RTitleCollapse)
    @State private var titleCollapse = RTitleProgress()
    /// Set inside the shell, whose edge owns the bottom margin and inset.
    @Environment(\.rShellTabEdge) private var shellTabEdge
    /// F568: the shell builds this page ahead of a swipe to it. The library is still read only once the page is the
    /// one shown (A14), and once: outside the shell a page is always shown, so it reads at once as before.
    @Environment(\.shellTab) private var shellTab
    /// The room under the page in the shell (the tab bar and home indicator): the scroll runs on through it (N1.2).
    @Environment(\.shellBarRoom) private var barRoom
    @State private var loadAsked = false

    var body: some View {
        VStack(spacing: RDimension.space0) {
            RTopBar(variant: .title(title: "podcasts", trailing: .none, collapse: titleCollapse))
                // F614: after the lock the title develops in place, last
                .rLockArrival(.title)
                // rows pass under the title on their way to the status bar's edge
                .zIndex(1)
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                // F659: the cards whoosh in every time the page comes up, not only after the lock
                .rArrivalReplay(shown: shellTab.isShown, ready: Self.stagesLockArrival(shown: true, state: model.viewState))
        }
        .shellPageCanvas() // F556: the shell's canvas, so a neighbour's shadow is never cut at the seam
        // F614: under the Face ID lock this page arrives card by card when it is the page up with its library on
        // it; in any other state the root dissolves it in whole
        .preference(key: LockArrivalStagedKey.self, value: Self.stagesLockArrival(shown: shellTab.isShown, state: model.viewState))
        .animation(reduceMotion ? nil : RMotion.standard(RNumber.motionDurationFast), value: model.viewState)
        // the failed page is the card alone: one buzz per error, and VoiceOver hears each attempt that fails
        .rErrorHaptic(isFailing: model.viewState == .failed)
        .rErrorAnnouncement(model.viewState == .failed ? Self.failedSpoken : nil, attempt: model.failedAttempts)
        // F548: the title only goes small over the library's scroll; a state without one (loading, empty, failed)
        // has nothing under the bar, so it is large again
        .onChange(of: Self.releaseFallback(for: model.viewState) == nil) { _, scrolls in
            if !scrolls {
                titleCollapse.value = 0
            }
        }
        .onChange(of: shellTab.isShown, initial: true) { _, shown in
            guard Self.loadsNow(shown: shown, asked: loadAsked) else { return }
            loadAsked = true
            Task { await model.load() }
        }
        .accessibilityIdentifier("podcasts")
    }

    /// The first read of the library: when the page is first the one shown, never again after it.
    static func loadsNow(shown: Bool, asked: Bool) -> Bool {
        shown && !asked
    }

    /// Paper draws the library only. The other states (loading, empty, error, offline) are not drawn:
    /// the shipped page shows the canvas for them, and the debug launcher shows the founder-review
    /// lean (`PodcastsUndrawnStates`, debug builds only).
    @ViewBuilder private var content: some View {
        switch model.viewState {
        case let .content(library):
            scroll { libraryRows(library) }
        case let .offline(saved?):
            // what's saved stays on screen; the offline line over it is undrawn (debug only)
            #if DEBUG
            undrawn
            #else
            scroll { libraryRows(saved) }
            #endif
        case .loading, .empty, .offline, .failed:
            undrawn
        }
    }

    @ViewBuilder private var undrawn: some View {
        #if DEBUG
        PodcastsUndrawnStates(state: model.viewState, retry: { Task { await model.retry() } }, library: { library in
            scroll { libraryRows(library) }
        })
        #else
        releaseUndrawn
        #endif
    }

    /// What Release shows for a state Paper doesn't draw. Never a blank tab (PC.live.tab): the empty
    /// and failed states have a line, offline with nothing saved has the offline line; only the short
    /// first load stays the canvas.
    enum Fallback: Equatable {
        case canvas, empty, failed, offline
    }

    /// The sheet a card opens: an episode's player, or a brief's (JR-2, any day's: it is fetched by its id).
    static func sheet(for hero: EpisodeHero) -> AppSheet? {
        hero.art == .brief ? .brief(id: hero.id) : .episode(id: hero.id)
    }

    static func sheet(for square: EpisodeSquare) -> AppSheet? {
        square.art == .brief ? .brief(id: square.id) : .episode(id: square.id)
    }

    /// F614: the page as it arrives after the lock: up, with the library drawn.
    static func stagesLockArrival(shown: Bool, state: PodcastsModel.ViewState) -> Bool {
        if case .content = state {
            return shown
        }
        return false
    }

    /// F614: the order the library arrives in after the lock: this week's card, "earlier", then the squares a
    /// row at a time (the two in a row together), as the journal's lines do.
    static func arrivalOrder(square index: Int, columns: Int, hasHero: Bool) -> Int {
        (hasHero ? 1 : 0) + 1 + index / max(columns, 1)
    }

    static let emptyLine = "your episodes bring together what you've shared."
    static let emptySubline = "they appear here as you write or talk about your days."
    static let failedLine = "the podcasts didn't load."
    /// D3's second line (F537): what is still safe.
    static let failedDetail = "your episodes are safe. it's the connection to them."
    /// What VoiceOver hears each time a load fails: both lines of the card.
    static let failedSpoken = "\(failedLine) \(failedDetail)"

    static func releaseFallback(for state: PodcastsModel.ViewState) -> Fallback? {
        switch state {
        case .loading: .canvas
        case .empty: .empty
        case .failed: .failed
        case .offline(nil): .offline
        case .content, .offline: nil
        }
    }

    @ViewBuilder private var releaseUndrawn: some View {
        switch Self.releaseFallback(for: model.viewState) {
        case .empty:
            // J9: the same scroll and placement as goals, so both tabs' empty states share a centre line
            REmptyPageScroll {
                REmptyLine(line: Self.emptyLine, subline: Self.emptySubline, symbol: RTab.podcasts.symbol, look: .orb)
            }
        case .failed:
            RErrorCard(message: Self.failedLine, detail: Self.failedDetail, retry: { Task { await model.retry() } })
                .padding(.horizontal, RDimension.spaceScreenMargin)
                .padding(.top, REdgeAnchor.firstRowRest) // F556: the card rests on the one line under every bar
                .frame(maxHeight: .infinity, alignment: .top)
        case .offline:
            VStack(alignment: .leading, spacing: RDimension.space3) {
                ROfflineLine(copy: .page)
                    .padding(.horizontal, RDimension.spaceScreenMargin)
                Spacer(minLength: 0)
            }
        case .canvas, nil:
            Color.clear
        }
    }

    /// The library's scroll. It runs to the screen's bottom edge so the progressive blur's band
    /// covers the home-indicator strip too: the cards dissolve into the canvas instead of being cut
    /// by a hard line at the safe area (screen-rules 17; QA batch 1). At rest the last card still
    /// ends above the safe area (the bottom inset is kept as a content margin). In the shell the
    /// scroll runs on under the tab bar to the screen's foot (N1.2, V1 A): its own rest margin is the
    /// bar's room plus the edge's clear reach, and the page's glass foot is told that room (`bottomInset`).
    private func scroll(@ViewBuilder _ rows: () -> some View) -> some View {
        // built here, outside the reader's escaping closure
        let column = VStack(alignment: .leading, spacing: RDimension.space8) {
            rows()
        }
        let inShell = shellTabEdge != nil
        return GeometryReader { proxy in
            ScrollView {
                column
                    .padding(.horizontal, RDimension.spaceScreenMargin)
                    .padding(.top, REdgeAnchor.firstRowRest) // F556: the one resting line on every tab page
                    .padding(.bottom, RDimension.space8)
            }
            // N1.2 (founder 7 Dec, V1 A): in the shell the scroll runs on under the tab bar to the screen's
            // foot, so the grid draws the rows that sit behind the glass foot instead of popping them in where
            // the page used to end. Its rest margin takes that room back (with the edge's clear reach, which an
            // inner margin replaces), and the edge is told it, so rows rest and the band starts where they did.
            .modifier(OwnBottomInset(length: inShell ? barRoom + REdgeAnchor.clear(.bottom) : proxy.safeAreaInsets.bottom))
            .padding(.bottom, inShell ? -barRoom : RDimension.space0)
            // the cards' shadows may spill sideways past the margins, and the cards run on under the
            // title and the tabs, where the page's edges soften them
            // (A5: no mask over the scroll view. It only kept a shadow from spilling more than a margin past the
            // page's sides, and cost a full-screen offscreen pass on every scroll frame.)
            .scrollClipDisabled()
            .rCollapsesTitle(titleCollapse)
            // the cards soften as they pass under the title, strongest at the status bar
            // F241 page edges, the bottom anchored to the screen's foot behind the tabs, in or out of the shell
            // (one rule on all four tab pages: the edge is always on, and lays its material only while something
            // is under it, REdgeAnchoredModifier.blurs; this page used to switch its whole edge off by its own test)
            // N1.2 (founder 7 Dec, V1 A): the glass foot is this page's alone; every other page keeps the plain foot
            .rPageEdges(bottomInset: inShell ? barRoom : nil, foot: .glass)
            .ignoresSafeArea(.container, edges: inShell ? [] : .bottom)
        }
    }

    @ViewBuilder private func libraryRows(_ library: PodcastsContent) -> some View {
        if let hero = library.hero {
            EpisodeHeroTile(hero: hero, open: Self.sheet(for: hero).flatMap(router.presenter))
                .rLockArrival(.piece(0))
        }
        if !library.earlier.isEmpty {
            // Paper 1FTX-0: 12 from "earlier" to the squares; RSectionLabel brings 4 of it
            VStack(alignment: .leading, spacing: RDimension.space2) {
                RSectionLabel(title: "earlier")
                    .rLockArrival(.piece(library.hero == nil ? 0 : 1))
                LazyVGrid(columns: columns, alignment: .leading, spacing: RDimension.space3) {
                    ForEach(Array(library.earlier.enumerated()), id: \.element.id) { index, square in
                        EpisodeSquareTile(square: square, open: Self.sheet(for: square).flatMap(router.presenter))
                            .rLockArrival(.piece(Self.arrivalOrder(square: index, columns: columns.count, hasHero: library.hero != nil)))
                            #if DEBUG
                            .onAppear {
                                if square.id == library.earlier.last?.id {
                                    model.loadMoreSample()
                                }
                            }
                            #endif
                    }
                }
            }
        }
    }

    /// Two columns 12 apart (Paper 1FTY-0); one at accessibility sizes.
    private var columns: [GridItem] {
        let count = dynamicTypeSize.isAccessibilitySize ? 1 : 2
        return Array(repeating: GridItem(.flexible(), spacing: RDimension.space3, alignment: .top), count: count)
    }
}

/// The page's own bottom content margin (the safe area it runs into), only outside the shell.
private struct OwnBottomInset: ViewModifier {
    let length: CGFloat?

    func body(content: Content) -> some View {
        if let length {
            content.contentMargins(.bottom, length, for: .scrollContent)
        } else {
            content
        }
    }
}
