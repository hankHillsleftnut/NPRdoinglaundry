//
//  DrawerHost.swift
//  V2.journal (dark) · JR-3: the journal and its drawer (Paper 1FOQ-0; build notes, journal pages
//  M4; screen rule 29). Closed, the journal fills the screen. Open, the journal slides right until
//  74 of its edge is left (the way back), and the drawer, as wide as the screen less 74 and the gutter,
//  slides in beside it. The status bar stays over both. Opens from the journal's drawer button or a
//  swipe from the screen's leading edge; closes from a tap or a swipe on the journal's edge, or
//  VoiceOver's escape.
//  B.drawer-b3 (change 7 · F145 F162 F167 F172 F194 F204 F209), the founder's B3-L1: the two pages turn
//  on a darker desk (`background.gutter`) with a wide gutter between them (`DrawerTurn.gap`). As they
//  pass they dip to motion.scale.behindSheet and come back (`DrawerTurn.depth`), each page's surface
//  growing by what the scale takes away so its edges stay on the screen's own edges, under the status
//  bar and under the tab bar (the shell says how far, `\.shellBarRoom`). Corners are the phone's own
//  (RDisplayCorner) at every moment, concentric with the glass. Each page has the soft 0.5 hairline
//  (depth.stroke.outer) wholly outside it; the drawer keeps background.underlay and the journal the canvas,
//  in light and dark (no fill changes in dark, F172).
//  Drawer Slide (principles/interaction-patterns.md): the journal follows the finger 1:1, stiffens past
//  either end toward a 28 pt stop it never passes (F204), goes through when its projected end passes
//  motion.gesture.drawerCommit of the travel, and lands on the sheet spring carrying the finger's speed,
//  capped so it settles inside the stop. One light tick (haptic.press) as it comes to rest open, and
//  one as it comes to rest closed (F194). Reduce Motion: the drawer fades, nothing slides or dips.
//
import SwiftUI

struct DrawerHost<Drawer: View, Journal: View>: View {
    @Binding var isOpen: Bool
    @ViewBuilder let drawer: (_ onHomeIndicator: Bool) -> Drawer
    @ViewBuilder let journal: () -> Journal

    init(
        isOpen: Binding<Bool>,
        @ViewBuilder drawer: @escaping (_ onHomeIndicator: Bool) -> Drawer,
        @ViewBuilder journal: @escaping () -> Journal
    ) {
        _isOpen = isOpen
        self.drawer = drawer
        self.journal = journal
    }

    /// PERF-AUDIT-1 A2: the two pages are built here, once for each pass of this body, and handed on as they are.
    /// The turn (`DrawerTurnHost`) runs its own body on every frame of a drag; when it also built the pages there,
    /// each frame made a new journal page with new closures, and the whole journal was laid out again 120 times a
    /// second. Both drawers are plain values until one is drawn, so building the pair costs nothing.
    var body: some View {
        DrawerTurnHost(isOpen: $isOpen, drawerOnIndicator: drawer(true), drawerOffIndicator: drawer(false), journal: journal())
    }

    /// How much of the journal stays in view when the drawer is open (build notes: screen − 74).
    static var journalEdge: CGFloat {
        RDimension.layoutDrawerPeek
    }

    /// F556: how far past its trailing edge the closed journal page still draws, so a card's shadow crosses the
    /// seam to the podcasts page whole (a card's widest shadow runs well inside this).
    static var shadowBleed: CGFloat {
        RDimension.space16
    }

    /// Where a swipe can start to open the drawer: the screen's leading edge.
    static var edgeSwipeWidth: CGFloat {
        RDimension.space5
    }

    /// What the shell needs to draw the pages' feet under the bar (F259), flat and closed included, so the
    /// feet settle with the pages instead of vanishing as they come to rest.
    static func foot(offset: CGFloat, travel: CGFloat, depth: CGFloat, screen: CGSize) -> ShellDrawerFoot {
        ShellDrawerFoot(offset: offset, travel: travel, depth: depth, corner: RDisplayCorner.radius(forScreenSize: screen))
    }

    /// The screen's centre as a point of this view, for the depth's anchor.
    static func centre(height: CGFloat, top: CGFloat, below: CGFloat) -> UnitPoint {
        guard height > 0 else { return .center }
        return UnitPoint(x: 0.5, y: (height + below - top) / (2 * height))
    }

    /// The animation for a change of `isOpen`: the release's own spring while one is settling, else the
    /// sheet spring (Reduce Motion: the fade).
    static func motion(releasing: Animation?, reduceMotion: Bool) -> Animation {
        RMotion.gated(releasing ?? RMotion.sheet, reduceMotion: reduceMotion)
    }

    /// Where the journal's leading edge is: the resting place plus the finger, stiffening past either
    /// end toward the 28 pt stop (`DrawerTurn.position`).
    static func position(isOpen: Bool, drag: CGFloat, travel: CGFloat) -> CGFloat {
        DrawerTurn.position(isOpen: isOpen, drag: drag, travel: travel)
    }

    /// Whether a release changes the drawer: the projected end (where the finger was heading) has
    /// passed `motion.gesture.drawerCommit` of the travel, in the direction that opens or closes it.
    static func opensAfterRelease(isOpen: Bool, projected: CGFloat, travel: CGFloat) -> Bool {
        if isOpen {
            return !RGesture.commits(projected: -projected, travel: travel, share: RNumber.motionGestureDrawerCommit)
        }
        return RGesture.commits(projected: projected, travel: travel, share: RNumber.motionGestureDrawerCommit)
    }
}

/// The turn itself: the two pages as built, following the finger.
private struct DrawerTurnHost<Drawer: View, Journal: View>: View {
    private typealias Host = DrawerHost<Drawer, Journal>

    @Binding var isOpen: Bool
    let drawerOnIndicator: Drawer
    let drawerOffIndicator: Drawer
    let journal: Journal

    init(isOpen: Binding<Bool>, drawerOnIndicator: Drawer, drawerOffIndicator: Drawer, journal: Journal) {
        _isOpen = isOpen
        self.drawerOnIndicator = drawerOnIndicator
        self.drawerOffIndicator = drawerOffIndicator
        self.journal = journal
        _shownOpen = State(initialValue: isOpen.wrappedValue)
        _restsOpen = State(initialValue: isOpen.wrappedValue)
    }

    /// The finger's travel while it is down (leading is positive); back to zero on release.
    @State private var drag: CGFloat = 0
    /// Where the pages are laid out: follows `isOpen` on a spring whose end is known, so the tick plays
    /// as it comes to rest (an open from the button and a release alike).
    @State private var shownOpen: Bool
    /// Where the drawer last came to rest, for the settle tick (F194).
    @State private var restsOpen: Bool
    /// Counts settles somewhere new: each one plays the tick.
    @State private var settles = 0
    /// True while a finger is down on either swipe; its end without `onEnded` (the system took the
    /// touch) puts the journal back on the spring.
    @GestureState private var touching = false
    /// F571 (TARGETS 13): how far the finger had gone when its swipe was recognised (nil between swipes): the
    /// drawer follows from there, so its first frame does not jump the 8 to 36 points the recogniser waited for.
    @State private var grip = DrawerGrip()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// How far the screen runs on below this view: the tab bar's room, when the shell draws one.
    @Environment(\.shellBarRoom) private var barRoom
    /// The screen's height in the shell (0 outside it), so the room under this view is measured, not summed.
    @Environment(\.shellScreenHeight) private var screenHeight
    /// F259: tells the shell where the pages are, so it draws their feet under the bar and moves the bar with the page.
    @Environment(\.shellDrawerFoot) private var reportFoot
    /// The last turn's geometry, so a settle can tell the shell where the pages are going on the same spring.
    @State private var turnTravel: CGFloat = 0
    @State private var turnScreen: CGSize = .zero
    /// In the shell, the one owner per touch (B.tab-swipe, change 2): a swipe right on the journal, or any
    /// swipe with the drawer open, is the drawer's, from anywhere on the page; a swipe left turns the pages.
    @Environment(\.shellSwipe) private var arbiter
    /// F300, F306: a swipe between the shell's pages is under way. The journal then lies flat like the page beside
    /// it: no desk and no corners of its own, so a round edge never sits next to a square one.
    @Environment(\.shellPaging) private var paging

    var body: some View {
        GeometryReader { proxy in
            let insets = proxy.safeAreaInsets
            let width = proxy.size.width + insets.leading + insets.trailing
            let travel = max(width - Host.journalEdge, RDimension.space0)
            let offset = Host.position(isOpen: shownOpen, drag: drag, travel: travel)
            let progress = travel > 0 ? offset / travel : 0
            // in the shell, measured against the screen (safe area added by stacks and pads doesn't add up there)
            let frame = proxy.frame(in: .global)
            let below = screenHeight > 0 ? max(screenHeight - frame.maxY, 0) : insets.bottom + barRoom
            let above = screenHeight > 0 ? max(frame.minY, 0) : insets.top
            let screen = CGSize(width: width, height: proxy.size.height + above + below)
            let depth = reduceMotion ? 1 : DrawerTurn.depth(progress: progress)
            let bleed = DrawerTurn.bleed(screenHeight: screen.height, depth: depth)
            let reach = PageReach(
                top: above + bleed,
                bottom: below + bleed,
                corner: DrawerTurn.corner(display: RDisplayCorner.radius(forScreenSize: screen), depth: depth, flat: paging)
            )

            ZStack(alignment: .topLeading) {
                // the desk: the deepest tone, under both pages and the tab bar
                RColor.backgroundGutter
                    .padding(.top, -above)
                    .padding(.bottom, -below)
                    .opacity(paging ? 0 : 1)
                    .allowsHitTesting(false)

                ZStack(alignment: .topLeading) {
                    drawerLayer(insets: insets, reach: reach, travel: travel, progress: progress)
                        .offset(x: reduceMotion ? RDimension.space0 : offset - travel)
                    journalLayer(reach: reach, progress: progress)
                        .offset(x: reduceMotion ? (isOpen ? travel : 0) : offset)
                        // closed: a swipe that starts on the leading edge opens; taps still reach the journal
                        .simultaneousGesture(swipe(travel: travel, fromEdgeOnly: true), including: arbiter == nil && !isOpen ? .all : .subviews)
                        .overlay(alignment: .leading) { closeStrip(offset: offset, travel: travel) }
                }
                // in the shell: a swipe anywhere on either page, when the shell's rule gives it to the drawer
                .simultaneousGesture(swipe(travel: travel, fromEdgeOnly: false), including: arbiter == nil ? .subviews : .all)
                // about the screen's centre, which sits below this view's own when the tab bar's room is under it
                .scaleEffect(depth, anchor: Host.centre(height: proxy.size.height, top: above, below: below))
            }
            .onChange(
                of: Host.foot(offset: reduceMotion ? (isOpen ? travel : 0) : offset, travel: travel, depth: depth, screen: screen),
                initial: true
            ) { _, foot in
                reportFoot(foot)
            }
            .onDisappear { reportFoot(nil) }
            .onChange(of: travel, initial: true) { _, now in turnTravel = now }
            .onChange(of: screen, initial: true) { _, now in turnScreen = now }
            .onChange(of: isOpen, initial: true) { _, open in
                arbiter?.drawerOpen = open
                guard open != shownOpen else { return }
                // the button, VoiceOver's escape, a route: the plain sheet spring
                settle(open: open, animation: RMotion.sheet)
            }
            .onChange(of: touching) { _, down in
                guard !down else { return }
                grip.slop = nil
                // after onEnded had its turn: a cancelled drag never got one
                Task { @MainActor in
                    guard drag != 0 else { return }
                    withAnimation(RMotion.gated(RMotion.sheet, reduceMotion: reduceMotion)) { drag = 0 }
                }
            }
            // F194: one light tick as the drawer comes to rest open or closed
            .sensoryFeedback(RHaptic.press, trigger: settles)
            // VoiceOver's two-finger scrub closes the drawer
            .accessibilityAction(.escape) { isOpen = false }
        }
    }

    /// How far a page's surface runs past this view (to the screen's edges and the depth's bleed), and its corner.
    private struct PageReach {
        let top: CGFloat
        let bottom: CGFloat
        let corner: CGFloat
    }

    /// The journals page: the drawer on background.underlay, its corners the display's, the hairline outside it.
    private func drawerLayer(insets: EdgeInsets, reach: PageReach, travel: CGFloat, progress: CGFloat) -> some View {
        (insets.bottom + barRoom > 0 ? drawerOnIndicator : drawerOffIndicator)
            .frame(width: max(travel - DrawerTurn.gap, RDimension.space0))
            .frame(maxHeight: .infinity)
            .ignoresSafeArea(.keyboard)
            .background {
                surface(RColor.backgroundUnderlay, reach: reach, edge: 1)
            }
            .mask {
                // the hairline sits just outside the page: the mask leaves it room
                RShape.rect(reach.corner)
                    .padding(-RDimension.sizeBorderHairline)
                    .padding(.top, -reach.top)
                    .padding(.bottom, -reach.bottom)
            }
            .opacity(reduceMotion ? progress : 1)
            .allowsHitTesting(isOpen)
            .accessibilityHidden(!isOpen)
    }

    /// The conversation page: the journal on the canvas, its corners the display's, the hairline
    /// outside it fading in over the first sixth of the turn.
    private func journalLayer(reach: PageReach, progress: CGFloat) -> some View {
        journal
            .allowsHitTesting(!isOpen)
            .accessibilityHidden(isOpen)
            .background {
                surface(RColor.backgroundCanvas, reach: reach, edge: DrawerTurn.edgeShown(progress: progress))
            }
            .mask {
                // the hairline sits just outside the page: the mask leaves it room
                RShape.rect(reach.corner)
                    .padding(-RDimension.sizeBorderHairline)
                    .padding(.top, -reach.top)
                    .padding(.bottom, -reach.bottom)
                    // F556: closed, the page is flush with the screen and its neighbour tab lies past its trailing edge;
                    // a card's shadow falls on over the seam there instead of being cut square mid-swipe
                    .padding(.trailing, progress.isZero ? -Host.shadowBleed : RDimension.space0)
            }
    }

    /// A page's surface run out to the screen's edges, with the 0.5 hairline wholly outside it (stroked
    /// at twice its width behind the page, so only the outer half shows over the desk).
    private func surface(_ colour: Color, reach: PageReach, edge: CGFloat) -> some View {
        let page = RShape.rect(reach.corner)
        return colour
            .clipShape(page)
            .background {
                page.stroke(RColor.depthStrokeOuter, lineWidth: RDimension.sizeBorderHairline * 2)
                    .opacity(edge)
            }
            .padding(.top, -reach.top)
            .padding(.bottom, -reach.bottom)
            .allowsHitTesting(false)
    }

    /// Open: the journal's visible edge takes the tap or swipe that closes it, and is VoiceOver's way back.
    @ViewBuilder
    private func closeStrip(offset: CGFloat, travel: CGFloat) -> some View {
        if isOpen {
            Color.clear
                .frame(width: Host.journalEdge)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .offset(x: offset)
                .onTapGesture { isOpen = false }
                // in the shell the drawer's own swipe already covers this edge
                .gesture(swipe(travel: travel, fromEdgeOnly: false), including: arbiter == nil ? .all : .subviews)
                .ignoresSafeArea()
                .accessibilityElement()
                .accessibilityLabel("back to the journal")
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { isOpen = false }
                .accessibilityIdentifier("drawer.close")
        }
    }

    /// Lays the pages out at `open` on `animation`; when they come to rest somewhere new, the tick.
    private func settle(open: Bool, animation: Animation) {
        withAnimation(Host.motion(releasing: animation, reduceMotion: reduceMotion), completionCriteria: .logicallyComplete) {
            drag = 0
            shownOpen = open
            // the shell's feet and bar move on this same spring (F259)
            reportFoot(Host.foot(offset: open ? turnTravel : 0, travel: turnTravel, depth: 1, screen: turnScreen))
        } completion: {
            guard shownOpen == open, drag == 0, DrawerTurn.ticks(landedOpen: open, restedOpen: restsOpen) else { return }
            restsOpen = open
            settles += 1
        }
    }

    /// Whether this drag moves the drawer. In the shell, the shell's rule decides for the anywhere swipe
    /// (`fromEdgeOnly` false) and the edge swipe stands aside; outside it, the edge swipe opens and the
    /// open journal's edge closes.
    private func owns(_ value: DragGesture.Value, fromEdgeOnly: Bool) -> Bool {
        if let arbiter {
            return !fromEdgeOnly && arbiter.owner(of: value) == .drawer
        }
        return !fromEdgeOnly || value.startLocation.x <= Host.edgeSwipeWidth
    }

    /// `fromEdgeOnly`: only a drag that starts within the leading edge counts (the open swipe).
    private func swipe(travel: CGFloat, fromEdgeOnly: Bool) -> some Gesture {
        DragGesture(minimumDistance: RDimension.space2, coordinateSpace: .global)
            .updating($touching) { _, state, _ in state = true }
            .onChanged { value in
                guard owns(value, fromEdgeOnly: fromEdgeOnly) else { return }
                var still = Transaction()
                still.disablesAnimations = true
                let slop = grip.slop ?? value.translation.width
                grip.slop = slop
                // C1 B: on a touch that began with the keyboard up, the first 64 pt only leans the drawer's pages
                let caught = ShellSwipeRule.caught(value.translation.width, slop: slop)
                withTransaction(still) { drag = arbiter?.followed(caught) ?? caught }
            }
            .onEnded { value in
                guard owns(value, fromEdgeOnly: fromEdgeOnly) else { return }
                let from = Host.position(isOpen: shownOpen, drag: drag, travel: travel)
                // judged on the frame the person sees: the projected travel, less what the drawer never followed (the
                // grip is let go when the contact lifts, after this)
                let ahead = ShellSwipeRule.caught(value.predictedEndTranslation.width, slop: grip.slop ?? 0)
                let projected = arbiter?.followed(ahead) ?? ahead
                // C1 B: a lift inside the keyboard's turn carries the pages' own speed, not the finger's
                let caught = ShellSwipeRule.caught(value.translation.width, slop: grip.slop ?? 0)
                let velocity = arbiter?.followedSpeed(value.velocity.width, caught: caught) ?? value.velocity.width
                let opens = Host.opensAfterRelease(isOpen: shownOpen, projected: projected, travel: travel)
                // the finger's speed toward where the drawer will rest, capped so it settles inside the stop (F204)
                let target = opens ? travel : 0
                let toGo = DrawerTurn.releaseSpeed(velocity: (target >= from ? 1 : -1) * velocity, distance: target - from)
                settle(open: opens, animation: RMotion.sheetReleased(velocity: toGo))
                isOpen = opens
            }
    }
}

/// Where a swipe on the drawer was caught. Not observed: only the gesture reads it, between frames.
@MainActor
final class DrawerGrip {
    var slop: CGFloat?
}
