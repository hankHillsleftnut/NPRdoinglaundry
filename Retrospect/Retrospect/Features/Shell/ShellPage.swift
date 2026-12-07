//
//  ShellPage.swift
//  V2 lane 0 · the app shell, built dark (plan-v2.md §1): the four places under the tab bar (RTabBar;
//  Paper 02 · components B18-0, and every tab screen's dock on p-J-0: JR-1, PC-1 1FSA-0, GL-1 1FZR-0,
//  YO-1 1G61-0). The shell owns which tab is showing. A tab's page is built the first time it is shown
//  and then stays mounted, so switching back keeps its scroll and its words (SCREEN-MAP §3.2 row 71);
//  each page is told whether it is the one showing and how often its tab was tapped again, so it can
//  pause what only matters on screen and scroll to its top. Each page owns its top bar, edge and blur.
//
//  It is reachable only from the launcher (`-Screen shell -State tabs -Data sample`): mounting it in
//  the app root is a founder-approved wiring PR, and ReleaseRouteTableTests fences this folder.
//  What each tab shows is passed in, so the shell never names a screen: today the launcher gives it
//  JR-1 on sample data. Only the tabs that have a page are live: the others are drawn in the bar but
//  inert (no selection, no haptic, "not built yet" to VoiceOver), so there is never a blank page.
//  The drawer (JR-3) is lane 1's: until it is built the journal's drawer button opens the account page,
//  as it does in the app today.
//
//  Layout: the pages, then the bar on the bottom safe area (Paper: the dock 32 above the screen edge,
//  which is the home indicator). A phone with no home indicator (iPhone SE: a bottom inset of 0) keeps
//  space3 (12) under the bar instead of ending flush at the edge: compact, not Paper's 32 (logged).
//  A page ends at the bar's top (TABBAR.blend, founder 27 Oct: nothing is cut off by the bar): its
//  own bottom part (the journal's composer) sits above the bar, never under it, and the shell sets
//  every page's tab edge to RProgressiveBlurStyle.tabBarBlend (`\.rShellTabEdge`): over the 90 above
//  the bar's top the content blurs (t², to blur.tab.max, colour kept) under canvas easing in on
//  gradient.fadeToCanvas to opaque, and the bar sits on the shell's canvas with no plate, so content
//  dissolves into the bar with no line, light and dark alike. The band runs under the page's own
//  bottom chrome (the composer, the mini-player), which floats over it, and the last row rests clear
//  of the band (a content margin of the band less that chrome). Reduce
//  Transparency: the canvas fade alone (RProgressBlur); Reduce Motion: unchanged. While the keyboard
//  is up the bar steps aside (it never rides on the keys) and the composer sits on the keyboard as it
//  does in JR-1. A tap on a tab turns the pages the way a swipe to that tab would (F315): they slide in the
//  swipe's direction on the swipe's own spring, across any page between in one move, and the bar's highlight
//  goes to the tapped tab at once (Reduce Motion: the switch); the bar plays haptic.tab for a tap.
//
//  G0b (plan-glue.md §1c; DISC L0-14, PCD-10): the sheet host and the mini-player are the shell's.
//  One RSheetHost wraps the pages AND the bar, so a sheet (an `AppSheet` from any page, or a page's
//  own `.rSheet`, whose host passes through here) covers the tab bar and the whole shell recedes
//  behind it (SCREEN-MAP §2). The mini-player, when the host gives one, floats space3 (12) above the
//  bar on the 24 margins on every tab (part 45; mini-player.md), stays put on a tab change, rises
//  space3 and fades in over motion.duration.slow (280, Reduce Motion: fade only) and steps aside with
//  the bar for the keyboard. Pages end above it, so it never covers their content. A NavigationStack
//  drops safe area added in SwiftUI, so a page inside one asks for the room again with
//  `.shellMiniPlayerRoom()` (JR.mini-overlap).
//
//  Phone batch, 16 Nov (F299 to F308): the mini-player belongs to the page it serves. On the journal it rests above the
//  box and rides the conversation page aside with the drawer; a swipe between pages carries it to its rest above the
//  bar. In that swipe the pages are flat sheets side by side, and the bar's highlight is the page mostly on screen.
//
import SwiftUI
import UIKit

/// Which tab is up, which tabs have been opened, and the "tapped again" counts.
@Observable
@MainActor
final class ShellModel {
    /// Changed only through `select(_:)`, which ignores a tab with no page.
    private(set) var selection: RTab {
        didSet { visited.insert(selection) }
    }

    /// The tabs that have a page; the bar shows the rest as inert.
    let available: Set<RTab>
    /// Tabs shown at least once: their pages are built and kept.
    private(set) var visited: Set<RTab>
    /// Counts re-taps of the selected tab, per tab (tab-bar.md rule 4).
    private(set) var reselects: [RTab: Int] = [:]
    /// The sheet over the shell (G0b); one at a time, and only one whose page is built.
    private(set) var sheet: AppSheet?
    /// The last sheet presented, kept after it is dismissed so it doesn't vanish while it slides away.
    private(set) var presented: AppSheet?
    /// Counts presentations: each one is its own request to the sheet host.
    private(set) var presentation = 0
    /// First home is up on the journal tab: the journal draws the one mini-player itself (F58).
    private(set) var firstHomeShowing = false

    func setFirstHome(_ showing: Bool) {
        firstHomeShowing = showing
    }

    /// Whether the shell's floating mini-player may show with this tab selected.
    static func floatingMiniPlayerAllowed(selection: RTab, firstHomeShowing: Bool) -> Bool {
        !(selection == .journal && firstHomeShowing)
    }

    /// Opens on `selection` if it has a page, else on the first tab that does (journal first).
    /// Whether a sheet has a page (the route table's answer; tests stand in for groups not built yet).
    private let sheetIsBuilt: (AppSheet) -> Bool

    init(
        selection: RTab = .journal,
        available: Set<RTab> = Set(RTab.allCases),
        sheetIsBuilt: ((AppSheet) -> Bool)? = nil,
        firstHomeShowing: Bool = false
    ) {
        self.firstHomeShowing = firstHomeShowing
        // the default is formed here, on the main actor (a default argument isn't)
        self.sheetIsBuilt = sheetIsBuilt ?? { AppRoutes.isBuilt($0) }
        let start = available.contains(selection) ? selection : RTab.allCases.first(where: available.contains) ?? selection
        self.available = available
        self.selection = start
        visited = [start]
    }

    /// Shows `tab`, if it has a page. A tab with nothing built leaves the selection as it is.
    func select(_ tab: RTab) {
        guard available.contains(tab) else { return }
        selection = tab
    }

    /// Builds `tab`'s page ahead of a swipe to it (it stays kept, as a visited tab does), if it has one.
    func prepare(_ tab: RTab) {
        guard available.contains(tab) else { return }
        visited.insert(tab)
    }

    /// The tabs with a page, in the bar's order: the strip a swipe turns through (change 2).
    var strip: [RTab] {
        RTab.allCases.filter(available.contains)
    }

    func reselect(_ tab: RTab) {
        reselects[tab, default: 0] += 1
    }

    /// Shows `sheet` over the shell (tab bar included). A sheet with nothing built, or a second sheet
    /// while one is up, is ignored (never two sheets at once).
    func present(_ sheet: AppSheet) {
        guard self.sheet == nil, sheetIsBuilt(sheet) else { return }
        self.sheet = sheet
        presented = sheet
        presentation += 1
    }

    /// Dismisses the sheet up, or only if it is still `presentation` (a late close never takes the next one).
    func dismissSheet(_ presentation: Int? = nil) {
        if let presentation, presentation != self.presentation {
            return
        }
        sheet = nil
    }

    /// What a tab's page is told.
    func context(for tab: RTab) -> ShellTabContext {
        ShellTabContext(isShown: tab == selection, reselects: reselects[tab, default: 0])
    }
}

struct ShellPage: View {
    @Bindable var model: ShellModel
    /// What's playing, floating above the bar on every tab (an RMiniPlayer); nil when nothing is loaded.
    var miniPlayer: AnyView?
    /// The page for a tab; nil when that tab has nothing built yet (the shell shows the canvas).
    let page: (RTab, ShellTabContext) -> AnyView?
    /// Stills only (the launcher's `-ShellPull`): the strip held this share of a page aside, as a finger would hold it.
    var heldPull: CGFloat = 0

    /// The keyboard is up: the bar steps aside so it never rides on the keys, and the page keeps the room.
    @State private var keyboardUp = false
    /// The mini-player's height, so the pages end above it.
    @State private var miniPlayerHeight: CGFloat = 0
    /// The bar's height with its padding, so a page can draw on to the screen's foot under it.
    @State private var barHeight: CGFloat = 0
    /// B.tab-swipe (change 2): the finger's pull on the strip of pages (0 at rest), the drawer's turn and the journal's
    /// lift, held apart from this view (A1, A2: a frame of a swipe never runs this body); then the pages' width, the
    /// landing tick, and the one owner per touch shared with the drawer.
    @State private var motion = ShellMotion()
    @State private var pageWidth: CGFloat = 0
    /// F315: the tab a tap is turning the strip to (the bar's highlight from the tap on), and the turn asked for:
    /// its pages are built first, then the strip slides (`slide`).
    @State private var tappedTab: RTab?
    @State private var tapTurn: TapAsk?
    @State private var landings = 0
    /// The tab whose rest the mini-player is at; it follows the selection on the tab change's own motion.
    @State private var playerTab: RTab?
    /// F302: the drawer's foot (settings), drawn in the bar's room while the drawer is open.
    @State private var drawerFootRow: ShellDrawerFootRow?
    @State private var arbiter = ShellSwipeArbiter()
    @State private var trace = ShellSwipeTrace()
    /// O2 B (`-DemoInput B`): what the one pill at the foot is on each page; the pages write it, the pill reads it.
    @State private var footInput = ShellFootInput()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        shellPerfBody("ShellPage")
        // one host over the pages and the bar: every sheet covers the tab bar (L0-14)
        return RSheetHost {
            // the screen's bottom inset: the home indicator's, 0 on a phone with a home button (iPhone SE)
            GeometryReader { proxy in
                let screenHeight = proxy.size.height + proxy.safeAreaInsets.top + proxy.safeAreaInsets.bottom
                shell(bottomInset: proxy.safeAreaInsets.bottom, screenHeight: screenHeight)
                    .environment(\.shellScreenHeight, screenHeight)
            }
            // the shell's own request sits BESIDE the pages, not on them: a preference set on a view
            // replaces the ones its subtree sent, so on the pages it would hide every page's sheet
            // (the same reason AccountPage asks from a background). One request per presentation.
            .background {
                ShellSheetRequest(model: model, presentation: model.presentation)
                    .id(model.presentation)
            }
        }
    }

    private func shell(bottomInset: CGFloat, screenHeight: CGFloat) -> some View {
        // The pages, then the bar under them, with no plate and no background of its own: a page ends
        // at the bar's top (its own bottom part, the journal's composer, sits above the bar, and its
        // shadow falls over the bar as Paper draws it) and the page's tab edge is the shell's
        // `tabBarBlend` (TABBAR.blend): blur and canvas rising over blur.tabBlend.rise to opaque
        // exactly at the bar's top, so content dissolves into the bar's canvas instead of being cut
        // by it. Nothing is drawn under the bar: what the band hides is gone.
        bind()
        return VStack(spacing: RDimension.space0) {
            pages
                .environment(\.rShellTabEdge, .tabBarBlend)
                .environment(\.shellSwipe, arbiter)
                .environment(\.shellFootInput, RInputLook.current.pinsToFoot ? footInput : nil)
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { pageWidth = $0 }
                // F568: the strip itself takes a swipe, so one can start while the last is still landing
                .contentShape(Rectangle())
                .simultaneousGesture(pager)
                .sensoryFeedback(RHaptic.tab, trigger: landings)
                // F315: the pages a tap turns through are built by now; the strip slides to the tapped tab
                .onChange(of: tapTurn) { _, ask in slide(ask) }
                .onChange(of: model.selection, initial: true) { _, tab in arbiter.tab = tab }
                .onChange(of: keyboardUp, initial: true) { _, up in arbiter.keyboardUp = up }
                .modifier(pageWords(bottomInset: bottomInset))
                .modifier(ShellNeighbours(model: model, arbiter: arbiter, motion: motion, busy: heldPull != 0 || keyboardUp))
                // F570: after the Face ID lock the mini-player develops in place, with the journal's box
                .overlay(alignment: .bottom) { ridingMiniPlayer(bottomInset: bottomInset, screenHeight: screenHeight).rLockArrival(.box) }
                // O2 B: the one pill at the foot of every page; the pages move under it, it stays
                .overlay(alignment: .bottom) { footPill(centreAbove: screenHeight / 2 - bottomInset - (keyboardUp ? RDimension.space0 : barHeight)) }
                .animation(RMotion.standard(RNumber.motionDurationSlow), value: floatingMiniPlayer == nil)
                .onChange(of: model.selection) { _, tab in
                    // F568: a tab change from outside while a landing is on its way (the landing's own change comes
                    // after it is finished): the strip rests on the new tab, whichever tab that is
                    if motion.landing != nil {
                        withTransaction(\.disablesAnimations, true) { motion.dropLanding() }
                    }
                    // a tab change from outside a swipe or a tap (a link, the mini-player's own ask)
                    guard playerTab != nil, playerTab != tab, tappedTab == nil else { return }
                    withAnimation(RMotion.standard(RNumber.motionDurationFast)) { playerTab = tab }
                }
            if !keyboardUp {
                // F570: after the Face ID lock the tabs develop in place
                ridingBar(bottomInset: bottomInset).rLockArrival(.tabs)
            }
        }
        // F259's feet sit UNDER the pages (f281): a page's overflow, the journal box's shadow, falls over
        // them and fades into the bar's room. Drawn over the pages, they cut that shadow with a flat band.
        .background(alignment: .bottom) {
            pageFeet(bottomInset: bottomInset)
        }
        .overlay(alignment: .bottom) { drawerFootRowLayer }
        .onAppear {
            // A13: the artwork's shader is compiled before the first tile is drawn, not on it
            RArtwork.prewarm()
            // a still held mid-swipe shows the pages beside the one up, as a finger's swipe builds them
            if heldPull != 0 {
                model.strip.forEach(model.prepare)
            }
        }
        .onPreferenceChange(ShellDrawerFootRowKey.self) { row in
            Task { @MainActor in drawerFootRow = row }
        }
        .background(RColor.backgroundCanvas.ignoresSafeArea())
        .modifier(ShellTouches(arbiter: arbiter, lifted: touchLifted))
        // F570: a sheet over the shell is not the journal alone: under the Face ID lock it dissolves in whole
        .transformPreference(LockArrivalStagedKey.self) { $0 = $0 && model.sheet == nil }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
            keyboardUp = true
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            keyboardUp = false
        }
        .accessibilityIdentifier("shell")
    }

    /// The shell's words to its pages, and theirs back (the same closures always: `ShellMotion`).
    private func pageWords(bottomInset: CGFloat) -> ShellPageWords {
        ShellPageWords(
            // the pages end above the mini-player: it never covers their content (mini-player.md rule)
            miniPlayerRoom: miniPlayerRoom,
            barRoom: keyboardUp ? RDimension.space0 : barHeight + bottomInset,
            journalMiniPlayer: NowPlayingSurface.journalShows(nowPlaying: miniPlayer != nil, firstHomeShowing: model.firstHomeShowing),
            held: heldPull != 0,
            motion: motion
        )
    }

    /// Gives the motion this shell and its turn of the strip; the closures the pages hold call through to them.
    private func bind() {
        motion.model = model
        motion.turnTo = { go(to: $0) }
    }

    /// The mini-player over the pages' end: 12 above the bar, as the system's floats; on the journal, 12 above the
    /// journal's box (F308), riding the conversation page aside as the drawer opens, never over the drawer (F305).
    @ViewBuilder
    private func ridingMiniPlayer(bottomInset: CGFloat, screenHeight: CGFloat) -> some View {
        if let floatingMiniPlayer {
            ShellPlayerSlot(
                motion: motion,
                player: floatingMiniPlayer
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { miniPlayerHeight = $0 }
                    .padding(.horizontal, RDimension.spaceScreenMargin),
                turn: restTurn,
                rest: playerTab ?? model.selection,
                journalLifts: !keyboardUp,
                rides: rides,
                centreAbove: screenHeight / 2 - bottomInset - (keyboardUp ? RDimension.space0 : barHeight)
            )
            .transition(miniPlayerArrives)
        }
    }

    /// O2 B: the pill over the pages' end, 16 above the bar (and above the keyboard while it types).
    @ViewBuilder
    private func footPill(centreAbove: CGFloat) -> some View {
        if RInputLook.current.pinsToFoot {
            ShellFootPill(motion: motion, input: footInput, turn: restTurn, rides: rides, keyboardUp: keyboardUp, centreAbove: centreAbove)
        }
    }

    /// The tabs' pages, every visited one kept and only the selected one shown.
    private var pages: some View {
        ZStack {
            ForEach(RTab.allCases) { tab in
                if model.visited.contains(tab) {
                    let context = model.context(for: tab)
                    // change 2: the pages lie side by side and follow the finger; only what is on screen draws. The
                    // slot reads the pull, so a frame of a swipe moves the page and never builds it again (A1)
                    ShellPageSlot(
                        motion: motion, tab: tab, isUp: context.isShown, runsPrompts: context.isShown || heldPull != 0,
                        place: place(of: tab), held: heldPull * pageWidth, width: pageWidth,
                        page: Group {
                            if let view = page(tab, context) {
                                view
                            } else {
                                RColor.backgroundCanvas
                            }
                        }
                        .environment(\.shellTab, context)
                        .environment(\.shellFootTab, tab)
                        // the shell's host draws the page's sheets (over the bar); pages present AppSheets here
                        .environment(\.rSheetHostAbove, true)
                        .appSheetPresent(motion.present)
                        // the pages end above the mini-player; the journal keeps its box at the bar and gives the
                        // player the room above the box itself (F308)
                        .safeAreaPadding(.bottom, tab == .journal ? RDimension.space0 : miniPlayerRoom)
                    )
                }
            }
        }
    }

    /// The bar, riding the conversation page aside while the drawer turns (F259), on the pages' feet.
    private func ridingBar(bottomInset: CGFloat) -> some View {
        // only the journal's drawer moves the bar, and only while the journal is up
        ShellBarSlot(motion: motion, model: model, turn: restTurn, tapped: tappedTab, rides: rides, bottomInset: bottomInset)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { barHeight = $0 }
            // C1 A, B: after a swipe lowered the keyboard, the bar rides back with it (as before otherwise). The bar
            // is drawn anew each time the keyboard goes, so this is read once, as it comes back
            .modifier(ShellBarKeyRise(rides: arbiter.keyLowered))
    }

    /// The pages' feet in the bar's room (F259), beneath the pages and the bar: from the bar's top to the
    /// screen's foot, so whatever a page lets fall past its end (the box's shadow) lies over them.
    @ViewBuilder
    private func pageFeet(bottomInset: CGFloat) -> some View {
        if !keyboardUp, rides {
            ShellFeetSlot(motion: motion, barHeight: barHeight, bottomInset: bottomInset)
        }
    }

    /// F302: settings sits at the drawer's very bottom, in the bar's room, on the home indicator. Over the pages:
    /// the drawer page's own surface runs on down there, and the bar has ridden aside with the conversation page.
    @ViewBuilder
    private var drawerFootRowLayer: some View {
        if !keyboardUp, rides, let drawerFootRow {
            ShellFootRowSlot(motion: motion, row: drawerFootRow, barHeight: barHeight)
        }
    }

    // MARK: - Swipe between pages (B.tab-swipe, change 2)

    /// Where a tab's page sits in the strip from the one up; its slot adds the finger's pull.
    private func place(of tab: RTab) -> CGFloat {
        let strip = model.strip
        guard let index = strip.firstIndex(of: tab), let here = strip.firstIndex(of: model.selection) else { return 0 }
        return CGFloat(index - here) * pageWidth
    }

    /// The strip at rest, with the still's held pull; the slots that follow the finger add its pull to this.
    private var restTurn: ShellSwipeRule.Turn {
        ShellSwipeRule.Turn(selection: model.selection, strip: model.strip, pull: heldPull * pageWidth, width: pageWidth)
    }

    /// The drawer's turn moves the bar, the feet and the mini-player: while the journal is the page up and no swipe
    /// between pages has it (F259, F305).
    private var rides: Bool {
        model.selection == .journal && heldPull == 0
    }

    /// One tap's ask to turn the strip; its own value each time, so the same tab tapped again mid-turn asks again.
    private struct TapAsk: Equatable {
        var turn: ShellSwipeRule.TapTurn
        var id: Int
    }

    /// A tap on the bar (or a page asking for a tab), F315: the pages turn the way a swipe to that tab would, on
    /// the swipe's spring, across any page between in one continuous move; the tab lights at once. A second tap
    /// mid-turn turns the strip on from where it is. Reduce Motion: the switch.
    private func go(to tab: RTab) {
        // F568: a swipe still landing is finished first, so the turn starts from the tab it landed on
        commitLanding()
        guard let turn = ShellSwipeRule.tapTurn(to: tab, from: model.selection, strip: model.strip, reduceMotion: reduceMotion) else {
            return
        }
        guard turn.slides else {
            model.select(tab)
            return
        }
        // the pages the turn passes are built first, where the strip stands now (never popping in mid-slide);
        // the slide starts once they are in the strip (`onChange(of: tapTurn)`)
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still) {
            turn.crossed.forEach(model.prepare)
            motion.turning = true
            tappedTab = tab
            tapTurn = TapAsk(turn: turn, id: (tapTurn?.id ?? 0) + 1)
        }
    }

    /// The strip slides to the tapped tab: every page moves to its new place on the swipe's spring, and the
    /// mini-player goes to its rest on that page with them (F308).
    private func slide(_ ask: TapAsk?) {
        guard let ask else { return }
        let target = ask.turn.target
        trace.released()
        withAnimation(RMotion.sheet, completionCriteria: .logicallyComplete) {
            model.select(target)
            playerTab = target
        } completion: {
            // a later tap has the strip now: it lands on its own
            guard tapTurn == ask else { return }
            tapTurn = nil
            tappedTab = nil
            landed()
        }
    }

    /// A contact has lifted, after onEnded had its turn. A cancelled gesture has no onEnded to release its scroll lock.
    private func touchLifted() {
        guard motion.paging else { return }
        withAnimation(RMotion.gated(RMotion.sheet, reduceMotion: reduceMotion), completionCriteria: .logicallyComplete) {
            motion.cancel()
        } completion: {
            landed()
        }
    }

    /// The swipe on the app's background: the pages follow the finger 1:1, stiffen past the first and the
    /// last, and on release land one page on (or back) on the sheet spring carrying the finger's speed,
    /// with the tab's tick. A swipe that starts on a card is the card's; on the journal, a swipe right (or
    /// any swipe with the drawer open) is the drawer's (`ShellSwipeRule`). Reduce Motion: nothing follows
    /// the finger; a swipe that would turn the page switches it with the cross-fade.
    private var pager: some Gesture {
        DragGesture(minimumDistance: RDimension.space2, coordinateSpace: .global)
            .onChanged { value in
                guard arbiter.owner(of: value) == .pages, !reduceMotion else { return }
                if !motion.paging {
                    // F568: a swipe caught while the last one lands: that landing is finished where it stands
                    commitLanding()
                    trace.dragBegan()
                }
                let strip = model.strip
                let index = strip.firstIndex(of: model.selection) ?? 0
                if !motion.paging {
                    motion.paging = true
                    motion.slop = value.translation.width
                    motion.turning = true
                    playerTab = model.selection
                    // the finger has the strip now: the highlight is the page mostly on screen again
                    tappedTab = nil
                    // the page the finger is pulling in is built as the swipe starts (then kept, as a visited tab is)
                    for near in [index - 1, index + 1] where strip.indices.contains(near) {
                        model.prepare(strip[near])
                    }
                }
                var still = Transaction()
                still.disablesAnimations = true
                withTransaction(still) {
                    // C1 B: on a touch that began with the keyboard up, the first 64 pt only leans the page
                    motion.pull = ShellSwipeRule.pull(
                        arbiter.followed(ShellSwipeRule.caught(value.translation.width, slop: motion.slop)),
                        index: index, count: strip.count, width: pageWidth
                    )
                }
            }
            .onEnded { value in
                defer { motion.paging = false }
                // F656: a swipe the pages began but no longer own at the lift (the drawer took it) lets the strip go,
                // so the pages never stay "turning" with the bar and the drawer's settings row held back
                guard arbiter.owner(of: value) == .pages else { return letGo() }
                let strip = model.strip
                guard let index = strip.firstIndex(of: model.selection) else { return letGo() }
                trace.released()
                let target = ShellSwipeRule.landing(
                    // judged on the frame the person sees: the finger's projected travel, less what the strip never followed
                    // (C1 B: and less the keyboard's turn, so the landing is judged on the page's own travel)
                    from: index, projected: arbiter.followed(ShellSwipeRule.caught(value.predictedEndTranslation.width, slop: motion.slop)),
                    width: pageWidth, count: strip.count
                )
                if reduceMotion {
                    go(to: strip[target])
                    return
                }
                // F568: the strip springs on to the landing page and the tab changes there, not at the lift
                // C1 B: a lift inside the keyboard's turn starts the spring at the page's own speed, not the finger's
                let speed = arbiter.followedSpeed(
                    value.velocity.width, caught: ShellSwipeRule.caught(value.translation.width, slop: motion.slop)
                )
                let release = ShellSwipeRule.release(pull: motion.pull, from: index, to: target, width: pageWidth, velocity: speed)
                var landing: ShellSwipeRule.Landing?
                let released = CACurrentMediaTime()
                if target != index {
                    // the landing page takes the touches from here on, and the next touch is judged on it
                    landing = motion.land(from: strip[index], to: strip[target])
                    arbiter.tab = strip[target]
                }
                withAnimation(RMotion.sheetReleased(velocity: release.speed), completionCriteria: .logicallyComplete) {
                    motion.pull = release.rest
                } completion: {
                    guard let landing else { return landed() }
                    // the spring can report its end early (from a still finger); the tab waits for the strip to rest all
                    // the same, unless a new swipe or a tap has finished this landing already
                    Task { @MainActor in
                        try? await Task.sleep(for: .seconds(max(0, ShellSwipeRule.landingTime - (CACurrentMediaTime() - released))))
                        if motion.landing == landing {
                            commitLanding()
                        }
                        // also when a tap or a tab change from outside finished it: the pages are at rest either way
                        landed()
                    }
                }
            }
    }

    /// F568: the strip is at its landing page (or the tab is needed now): the tab changes and the pages' new places take
    /// up the pull in the same pass, so nothing on screen moves (`ShellMotion.commitLanding`).
    private func commitLanding() {
        guard motion.landing != nil else { return }
        trace.atRest()
        withTransaction(\.disablesAnimations, true) {
            if let tab = motion.commitLanding(selection: model.selection)?.select {
                model.select(tab)
                playerTab = tab
            }
        }
        // the tab's tick, as the page lands (or the moment a new swipe takes it over)
        landings += 1
    }

    /// F656: a lift that is not the pages' own: the strip is put back at rest without a landing.
    private func letGo() {
        guard motion.paging || motion.turning else { return }
        withTransaction(\.disablesAnimations, true) { motion.pull = 0 }
        motion.paging = false
        landed()
    }

    /// The pages have come to rest: the journal takes its desk and corners back, unless a new swipe already has them.
    private func landed() {
        if !motion.paging, motion.pull == 0, tapTurn == nil {
            motion.turning = false
            trace.landed()
        }
    }

    /// The mini-player while it may show: something is loaded and the keyboard is down (F274, `NowPlayingSurface`).
    private var floatingMiniPlayer: AnyView? {
        NowPlayingSurface.bottomShows(
            nowPlaying: miniPlayer != nil, keyboardUp: keyboardUp, selection: model.selection, firstHomeShowing: model.firstHomeShowing
        ) ? miniPlayer : nil
    }

    /// What the mini-player takes from the bottom of the pages: nothing while it isn't showing.
    private var miniPlayerRoom: CGFloat {
        Self.miniPlayerRoom(showing: floatingMiniPlayer != nil, height: miniPlayerHeight)
    }

    static func miniPlayerRoom(showing: Bool, height: CGFloat) -> CGFloat {
        showing ? height + RDimension.space3 : RDimension.space0
    }

    /// Rises space3 and fades in (mini-player.md motion); Reduce Motion: the fade only.
    private var miniPlayerArrives: AnyTransition {
        reduceMotion ? .opacity : .opacity.combined(with: .offset(y: RDimension.space3))
    }
}
