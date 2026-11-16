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
//  does in JR-1. A tab change cross-fades the page, edge included, over motion.duration.fast (Reduce
//  Motion: none); the bar plays haptic.tab for a tap.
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

/// What the shell tells a tab's page: whether it is the one on screen, and how many times its tab was
/// tapped again (scroll to the top when it changes). A page gets it in its builder and, for any view
/// inside it, in the environment (`\.shellTab`). A kept page that isn't shown is still mounted
/// (opacity 0): a page that plays, polls or animates pauses on `isShown == false`.
struct ShellTabContext: Equatable {
    var isShown: Bool
    var reselects: Int
}

extension EnvironmentValues {
    /// The shell's word to the page this view is in. Outside the shell: shown, never re-tapped.
    @Entry var shellTab = ShellTabContext(isShown: true, reselects: 0)
    /// The room the mini-player takes above the bar right now; 0 outside the shell or while it isn't showing.
    @Entry var shellMiniPlayerRoom: CGFloat = 0
    /// B.drawer-b3: how far the screen runs on below a page, under the tab bar (the bar and the home
    /// indicator), so a page drawn to the screen's foot (the journal's turning pages) reaches it. 0 outside
    /// the shell and while the keyboard is up (the bar steps aside).
    @Entry var shellBarRoom: CGFloat = 0
    /// The screen's height, so a page that draws to the screen's edges can measure the room under it; 0 outside the shell.
    @Entry var shellScreenHeight: CGFloat = 0
    /// A page's word to the shell: show this tab (first home's learned card opens You). Outside the shell: nothing.
    @Entry var shellSelectTab: (RTab) -> Void = { _ in }
    /// The journal says whether first home is up: its own episode row is then the one mini-player (F58), so the
    /// shell's floating one stays down while the journal tab is showing. Outside the shell: nothing.
    @Entry var shellFirstHome: (Bool) -> Void = { _ in }
}

extension View {
    /// Keeps this view clear of the shell's mini-player from inside a NavigationStack. The shell pads its
    /// pages' safe area, but a NavigationStack's content doesn't inherit safe area added in SwiftUI: apply
    /// this inside the stack, on the root and on each destination. Outside a stack it would pad twice.
    func shellMiniPlayerRoom() -> some View {
        modifier(ShellMiniPlayerRoom())
    }
}

private struct ShellMiniPlayerRoom: ViewModifier {
    @Environment(\.shellMiniPlayerRoom) private var room

    func body(content: Content) -> some View {
        content.safeAreaPadding(.bottom, room)
    }
}

struct ShellPage: View {
    @Bindable var model: ShellModel
    /// What's playing, floating above the bar on every tab (an RMiniPlayer); nil when nothing is loaded.
    var miniPlayer: AnyView?
    /// The page for a tab; nil when that tab has nothing built yet (the shell shows the canvas).
    let page: (RTab, ShellTabContext) -> AnyView?

    /// The keyboard is up: the bar steps aside so it never rides on the keys, and the page keeps the room.
    @State private var keyboardUp = false
    /// The mini-player's height, so the pages end above it.
    @State private var miniPlayerHeight: CGFloat = 0
    /// The bar's height with its padding, so a page can draw on to the screen's foot under it.
    @State private var barHeight: CGFloat = 0
    /// B.tab-swipe (change 2): the finger's pull on the strip of pages (0 at rest), the pages' width, the
    /// cross-fade veil for a tap, the landing tick, and the one owner per touch shared with the drawer.
    @State private var pagerDrag = ShellPagerDrag()
    @GestureState private var touchID: Int?
    @State private var pageWidth: CGFloat = 0
    @State private var veil: Double = 1
    /// The tab a tap is fading to; a second tap while the old page fades out only changes where it lands.
    @State private var fadingTo: RTab?
    /// F259: where the journal's pages are during the drawer's turn (nil flat and closed).
    @State private var drawerFoot: ShellDrawerFoot?
    @State private var landings = 0
    @State private var arbiter = ShellSwipeArbiter()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // one host over the pages and the bar: every sheet covers the tab bar (L0-14)
        RSheetHost {
            // the screen's bottom inset: the home indicator's, 0 on a phone with a home button (iPhone SE)
            GeometryReader { proxy in
                shell(bottomInset: proxy.safeAreaInsets.bottom)
                    .environment(\.shellScreenHeight, proxy.size.height + proxy.safeAreaInsets.top + proxy.safeAreaInsets.bottom)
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

    private func shell(bottomInset: CGFloat) -> some View {
        // The pages, then the bar under them, with no plate and no background of its own: a page ends
        // at the bar's top (its own bottom part, the journal's composer, sits above the bar, and its
        // shadow falls over the bar as Paper draws it) and the page's tab edge is the shell's
        // `tabBarBlend` (TABBAR.blend): blur and canvas rising over blur.tabBlend.rise to opaque
        // exactly at the bar's top, so content dissolves into the bar's canvas instead of being cut
        // by it. Nothing is drawn under the bar: what the band hides is gone.
        VStack(spacing: RDimension.space0) {
            pages
                .environment(\.rShellTabEdge, .tabBarBlend)
                .environment(\.shellSwipe, arbiter)
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { pageWidth = $0 }
                .simultaneousGesture(pager)
                .scrollDisabled(pagerDrag.paging)
                .opacity(veil)
                .sensoryFeedback(RHaptic.tab, trigger: landings)
                .onChange(of: model.selection, initial: true) { _, tab in arbiter.tab = tab }
                .onChange(of: keyboardUp, initial: true) { _, up in arbiter.keyboardUp = up }
                // the pages end above the mini-player: it never covers their content (mini-player.md rule)
                .environment(\.shellMiniPlayerRoom, miniPlayerRoom)
                .environment(\.shellBarRoom, keyboardUp ? RDimension.space0 : barHeight + bottomInset)
                .environment(\.shellSelectTab) { go(to: $0) }
                .environment(\.shellDrawerFoot) { foot in
                    // kept whatever tab is up, so the journal comes back to its latest; only the journal shows it
                    if foot != drawerFoot {
                        drawerFoot = foot
                    }
                }
                .environment(\.shellFirstHome) { model.setFirstHome($0) }
                .safeAreaPadding(.bottom, miniPlayerRoom)
                .overlay(alignment: .bottom) {
                    if let floatingMiniPlayer {
                        floatingMiniPlayer
                            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { miniPlayerHeight = $0 }
                            .padding(.horizontal, RDimension.spaceScreenMargin)
                            .padding(.bottom, RDimension.space3)
                            // the page's edge runs under the player's room: it floats over the
                            // dissolving content, 12 above the bar, as the system's does
                            .transition(miniPlayerArrives)
                    }
                }
                .animation(RMotion.standard(RNumber.motionDurationSlow), value: floatingMiniPlayer == nil)
            if !keyboardUp {
                ridingBar(bottomInset: bottomInset)
            }
        }
        // F259's feet sit UNDER the pages (f281): a page's overflow, the journal box's shadow, falls over
        // them and fades into the bar's room. Drawn over the pages, they cut that shadow with a flat band.
        .background(alignment: .bottom) {
            pageFeet(bottomInset: bottomInset)
        }
        .background(RColor.backgroundCanvas.ignoresSafeArea())
        .simultaneousGesture(touchLifecycle)
        .onChange(of: touchID) { touchEnded(from: $0, to: $1) }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
            keyboardUp = true
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            keyboardUp = false
        }
        .accessibilityIdentifier("shell")
    }

    /// The tabs' pages, every visited one kept and only the selected one shown.
    private var pages: some View {
        ZStack {
            ForEach(RTab.allCases) { tab in
                if model.visited.contains(tab) {
                    let context = model.context(for: tab)
                    Group {
                        if let view = page(tab, context) {
                            view
                        } else {
                            RColor.backgroundCanvas
                        }
                    }
                    .environment(\.shellTab, context)
                    // the shell's host draws the page's sheets (over the bar); pages present AppSheets here
                    .environment(\.rSheetHostAbove, true)
                    .appSheetPresent { model.present($0) }
                    // change 2: the pages lie side by side and follow the finger; only what is on screen draws
                    .offset(x: offset(of: tab))
                    .opacity(abs(offset(of: tab)) < max(pageWidth, 1) ? 1 : 0)
                    .allowsHitTesting(context.isShown)
                    .accessibilityHidden(!context.isShown)
                }
            }
        }
    }

    /// The bar, riding the conversation page aside while the drawer turns (F259), on the pages' feet.
    private func ridingBar(bottomInset: CGFloat) -> some View {
        // only the journal's drawer moves the bar, and only while the journal is up
        let drawerFoot = model.selection == .journal ? drawerFoot : nil
        return bar(bottomInset: bottomInset)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { barHeight = $0 }
            // F259: the bar rides the conversation page aside as the drawer opens, never over the drawer
            .scaleEffect(drawerFoot?.depth ?? 1)
            .offset(x: (drawerFoot?.offset ?? 0) * (drawerFoot?.depth ?? 1))
    }

    /// The pages' feet in the bar's room (F259), beneath the pages and the bar: from the bar's top to the
    /// screen's foot, so whatever a page lets fall past its end (the box's shadow) lies over them.
    @ViewBuilder
    private func pageFeet(bottomInset: CGFloat) -> some View {
        if !keyboardUp, model.selection == .journal, let drawerFoot {
            Color.clear
                .frame(height: barHeight)
                .background(alignment: .top) {
                    GeometryReader { proxy in
                        ShellDrawerFootLayer(foot: drawerFoot, screenWidth: proxy.size.width)
                    }
                    .padding(.bottom, -bottomInset)
                }
                .allowsHitTesting(false)
        }
    }

    /// The bar on the bottom safe area (Paper: the dock 32 above the screen edge), on the shell's
    /// canvas: the page's edge reaches full canvas at the bar's top, so the two meet with no line.
    private func bar(bottomInset: CGFloat) -> some View {
        RTabBar(
            selection: Binding(get: { model.selection }, set: { go(to: $0) }),
            available: model.available
        ) { tab in
            // a tap on the page that is fading out is a way back to it, not a re-tap (change 3)
            if fadingTo == nil {
                model.reselect(tab)
            } else {
                go(to: tab)
            }
        }
        .padding(.bottom, max(RDimension.space0, RDimension.space3 - bottomInset))
    }

    // MARK: - Swipe between pages (B.tab-swipe, change 2)

    /// Where a tab's page sits: its place in the strip from the one up, plus the finger's pull.
    private func offset(of tab: RTab) -> CGFloat {
        let strip = model.strip
        guard let index = strip.firstIndex(of: tab), let here = strip.firstIndex(of: model.selection) else { return 0 }
        return CGFloat(index - here) * pageWidth + pagerDrag.pull
    }

    /// A tap on the bar (or a page asking for a tab): the old page fades out, then the new one fades in,
    /// never two pages over each other (change 3). Reduce Motion: the switch.
    private func go(to tab: RTab) {
        let step = ShellTabFade.tap(
            tab, selection: model.selection, fading: fadingTo != nil, available: model.available, reduceMotion: reduceMotion
        )
        // change 3: one fade at a time, so a quick second tap never swaps a page in at full strength;
        // it only changes where the fade lands, back on the page that is fading out included
        guard step == .start else {
            if step == .retarget {
                fadingTo = tab
            } else {
                model.select(tab)
            }
            return
        }
        fadingTo = tab
        withAnimation(RMotion.exit(RNumber.motionDurationFast), completionCriteria: .logicallyComplete) {
            veil = 0
        } completion: {
            let target = fadingTo ?? tab
            fadingTo = nil
            var still = Transaction()
            still.disablesAnimations = true
            withTransaction(still) {
                pagerDrag.pull = 0
                model.select(target)
            }
            withAnimation(RMotion.standard(RNumber.motionDurationFast)) { veil = 1 }
        }
    }

    private func touchEnded(from ended: Int?, to current: Int?) {
        guard current == nil, let ended else { return }
        // Let onEnded land normally first. A cancelled gesture has no onEnded to release its scroll lock.
        Task { @MainActor in
            guard touchID == nil, arbiter.touchID == ended else { return }
            arbiter.endTouch(ended)
            guard pagerDrag.paging else { return }
            withAnimation(RMotion.gated(RMotion.sheet, reduceMotion: reduceMotion)) { pagerDrag.cancel() }
        }
    }

    /// Observe each contact before a drag is recognized, including a new tap immediately after a drag.
    private var touchLifecycle: some Gesture {
        DragGesture(minimumDistance: RDimension.space0, coordinateSpace: .global)
            .updating($touchID) { _, id, _ in
                if id == nil {
                    id = arbiter.beginTouch()
                }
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
                let strip = model.strip
                let index = strip.firstIndex(of: model.selection) ?? 0
                if !pagerDrag.paging {
                    pagerDrag.paging = true
                    // the page the finger is pulling in is built as the swipe starts (then kept, as a visited tab is)
                    for near in [index - 1, index + 1] where strip.indices.contains(near) {
                        model.prepare(strip[near])
                    }
                }
                var still = Transaction()
                still.disablesAnimations = true
                withTransaction(still) {
                    pagerDrag.pull = ShellSwipeRule.pull(value.translation.width, index: index, count: strip.count, width: pageWidth)
                }
            }
            .onEnded { value in
                defer { pagerDrag.paging = false }
                guard arbiter.owner(of: value) == .pages else { return }
                let strip = model.strip
                guard let index = strip.firstIndex(of: model.selection) else { return }
                let target = ShellSwipeRule.landing(
                    from: index, projected: value.predictedEndTranslation.width, width: pageWidth, count: strip.count
                )
                if reduceMotion {
                    go(to: strip[target])
                    return
                }
                if target != index {
                    // the new page is up, and the picture stays where the finger left it
                    var still = Transaction()
                    still.disablesAnimations = true
                    withTransaction(still) {
                        model.select(strip[target])
                        pagerDrag.pull += CGFloat(target - index) * pageWidth
                    }
                    // a swipe that lands while a tap's fade runs decides where that fade ends too
                    if fadingTo != nil {
                        fadingTo = strip[target]
                    }
                }
                let toward = (pagerDrag.pull > 0 ? -1 : 1) * value.velocity.width
                let speed = DrawerTurn.releaseSpeed(velocity: toward, distance: -pagerDrag.pull)
                withAnimation(RMotion.sheetReleased(velocity: speed), completionCriteria: .logicallyComplete) {
                    pagerDrag.pull = 0
                } completion: {
                    if target != index {
                        landings += 1
                    }
                }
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
        floatingMiniPlayer == nil ? RDimension.space0 : miniPlayerHeight + RDimension.space3
    }

    /// Rises space3 and fades in (mini-player.md motion); Reduce Motion: the fade only.
    private var miniPlayerArrives: AnyTransition {
        reduceMotion ? .opacity : .opacity.combined(with: .offset(y: RDimension.space3))
    }
}

/// Change 3: what a tap on a tab (the bar's, a page's ask) does to the cross-fade.
enum ShellTabFade: Equatable {
    /// No fade: the tab already up, a tab with no page, or Reduce Motion (the switch).
    case select
    /// The old page fades out, then the new one fades in.
    case start
    /// A fade is running: it lands on this tab instead, the page that is fading out included.
    case retarget

    static func tap(_ tab: RTab, selection: RTab, fading: Bool, available: Set<RTab>, reduceMotion: Bool) -> Self {
        guard available.contains(tab) else { return .select }
        if fading {
            return .retarget
        }
        return tab == selection || reduceMotion ? .select : .start
    }
}

/// The shell's request for one presentation of an AppSheet. Keyed by the presentation, so a sheet asked
/// for while the last one slides away is a new request (the host opens it once the last has closed), and
/// the closing one keeps its own page and can only dismiss itself.
private struct ShellSheetRequest: View {
    let model: ShellModel
    let presentation: Int

    var body: some View {
        let sheet = model.presented
        Color.clear
            .rSheet(isPresented: shown, detent: sheet.map { AppRoutes.detent(for: $0) } ?? .full) {
                if let sheet {
                    AppRoutes.sheet(for: sheet, in: AppRouteContext(back: { model.dismissSheet(presentation) }))
                }
            }
    }

    private var shown: Binding<Bool> {
        Binding(get: { model.sheet != nil && model.presentation == presentation }, set: { isShown in
            if !isShown {
                model.dismissSheet(presentation)
            }
        })
    }
}
