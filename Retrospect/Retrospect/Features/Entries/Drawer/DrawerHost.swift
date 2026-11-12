//
//  DrawerHost.swift
//  V2.journal (dark) · JR-3: the journal and its drawer (Paper 1FOQ-0; build notes, journal pages
//  M4; screen rule 29). Closed, the journal fills the screen. Open, the journal slides right until
//  74 of its edge is left (the way back), rounded to radius.display (the phone's own corner, read per model by RDisplayCorner,
//  radius.display when unknown; tied to drag progress, 0 closed and full when open) with the overlay shadow (Paper
//  1FP7-0), and the drawer lies behind it on background.underlay, as wide as the screen less 74.
//  The status bar stays over both layers. Opens from the journal's drawer button or a swipe from
//  the screen's leading edge; closes from a tap or a swipe on the journal's edge, or VoiceOver's
//  escape. Moves on the sheet spring; with Reduce Motion it fades instead of sliding far.
//  Drawer Slide (principles/interaction-patterns.md): the journal follows the finger 1:1, stiffens past
//  either end (RGesture.rubberBand), goes through when its projected end passes motion.gesture.drawerCommit
//  of the travel, and lands on the spring carrying the finger's speed (a flick arrives faster than a nudge).
//
import SwiftUI

struct DrawerHost<Drawer: View, Journal: View>: View {
    @Binding var isOpen: Bool
    @ViewBuilder let drawer: (_ onHomeIndicator: Bool) -> Drawer
    @ViewBuilder let journal: () -> Journal

    /// How much of the journal stays in view when the drawer is open (build notes: screen − 74).
    static var journalEdge: CGFloat {
        RDimension.layoutDrawerPeek
    }

    /// Where a swipe can start to open the drawer: the screen's leading edge.
    static var edgeSwipeWidth: CGFloat {
        RDimension.space5
    }

    /// The finger's travel while it is down (leading is positive); back to zero on release.
    @State private var drag: CGFloat = 0
    /// True while a finger is down on either swipe; its end without `onEnded` (the system took the
    /// touch) puts the journal back on the spring.
    @GestureState private var touching = false
    /// The release's spring, carrying the finger's speed, for the change of `isOpen` it causes.
    @State private var releasing: Animation?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { proxy in
            let insets = proxy.safeAreaInsets
            let width = proxy.size.width + insets.leading + insets.trailing
            let travel = max(width - Self.journalEdge, RDimension.space0)
            let offset = Self.position(isOpen: isOpen, drag: drag, travel: travel)
            let progress = travel > 0 ? offset / travel : 0
            let screen = CGSize(width: width, height: proxy.size.height + insets.top + insets.bottom)

            ZStack(alignment: .topLeading) {
                RColor.backgroundUnderlay
                    .ignoresSafeArea()

                drawer(insets.bottom > 0)
                    .frame(width: travel)
                    .frame(maxHeight: .infinity)
                    .ignoresSafeArea(.keyboard)
                    .opacity(reduceMotion ? progress : 1)
                    .allowsHitTesting(isOpen)
                    .accessibilityHidden(!isOpen)

                journalLayer(insets: insets, progress: progress, screen: screen)
                    .offset(x: reduceMotion ? (isOpen ? travel : 0) : offset)
                    // closed: a swipe that starts on the leading edge opens; taps still reach the journal
                    .simultaneousGesture(swipe(travel: travel, fromEdgeOnly: true), including: isOpen ? .subviews : .all)
                    .overlay(alignment: .leading) { closeStrip(offset: offset, travel: travel) }
            }
            .animation(Self.motion(releasing: releasing, reduceMotion: reduceMotion), value: isOpen)
            .onChange(of: touching) { _, down in
                guard !down else { return }
                // after onEnded had its turn: a cancelled drag never got one
                Task { @MainActor in
                    guard drag != 0 else { return }
                    withAnimation(RMotion.gated(RMotion.sheet, reduceMotion: reduceMotion)) { drag = 0 }
                }
            }
            // VoiceOver's two-finger scrub closes the drawer
            .accessibilityAction(.escape) { isOpen = false }
        }
    }

    /// The journal, drawn as a card while it is pushed: a canvas card with the overlay shadow
    /// behind it, and the page masked to the card's corners (the card runs under the status bar
    /// and the home indicator, as Paper draws it).
    private func journalLayer(insets: EdgeInsets, progress: CGFloat, screen: CGSize) -> some View {
        // the phone's own corner (RDisplayCorner) times the drag, held to 0...1 so the rubber band
        // past either end never over-rounds or goes negative
        let radius = RDisplayCorner.radius(forScreenSize: screen) * min(max(progress, 0), 1)
        let card = RShape.rect(radius)
        return journal()
            .allowsHitTesting(!isOpen)
            .accessibilityHidden(isOpen)
            .mask {
                card.padding(.top, -insets.top).padding(.bottom, -insets.bottom)
            }
            .background {
                // the shared overlay depth (Paper 1FP7-0: outer 0.5, 0 4 12 and 0 24 48 −12), only while pushed
                Color.clear
                    .rOverlay(radius)
                    .padding(.top, -insets.top)
                    .padding(.bottom, -insets.bottom)
                    .opacity(progress > 0 ? 1 : 0)
            }
    }

    /// Open: the journal's visible edge takes the tap or swipe that closes it, and is VoiceOver's way back.
    @ViewBuilder
    private func closeStrip(offset: CGFloat, travel: CGFloat) -> some View {
        if isOpen {
            Color.clear
                .frame(width: Self.journalEdge)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .offset(x: offset)
                .onTapGesture { isOpen = false }
                .gesture(swipe(travel: travel, fromEdgeOnly: false))
                .ignoresSafeArea()
                .accessibilityElement()
                .accessibilityLabel("back to the journal")
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { isOpen = false }
                .accessibilityIdentifier("drawer.close")
        }
    }

    /// The animation for a change of `isOpen`: the release's own spring while one is settling, else the sheet spring.
    static func motion(releasing: Animation?, reduceMotion: Bool) -> Animation {
        RMotion.gated(releasing ?? RMotion.sheet, reduceMotion: reduceMotion)
    }

    /// Where the journal's leading edge is: the resting place plus the finger, stiffening past either end.
    static func position(isOpen: Bool, drag: CGFloat, travel: CGFloat) -> CGFloat {
        let raw = (isOpen ? travel : 0) + drag
        if raw < 0 {
            return RGesture.rubberBand(overshoot: raw, range: travel)
        }
        if raw > travel {
            return travel + RGesture.rubberBand(overshoot: raw - travel, range: travel)
        }
        return raw
    }

    /// Whether a release changes the drawer: the projected end (where the finger was heading) has
    /// passed `motion.gesture.drawerCommit` of the travel, in the direction that opens or closes it.
    static func opensAfterRelease(isOpen: Bool, projected: CGFloat, travel: CGFloat) -> Bool {
        if isOpen {
            return !RGesture.commits(projected: -projected, travel: travel, share: RNumber.motionGestureDrawerCommit)
        }
        return RGesture.commits(projected: projected, travel: travel, share: RNumber.motionGestureDrawerCommit)
    }

    /// `fromEdgeOnly`: only a drag that starts within the leading edge counts (the open swipe).
    private func swipe(travel: CGFloat, fromEdgeOnly: Bool) -> some Gesture {
        DragGesture(minimumDistance: RDimension.space2, coordinateSpace: .global)
            .updating($touching) { _, state, _ in state = true }
            .onChanged { value in
                guard !fromEdgeOnly || value.startLocation.x <= Self.edgeSwipeWidth else { return }
                releasing = nil
                drag = value.translation.width
            }
            .onEnded { value in
                guard !fromEdgeOnly || value.startLocation.x <= Self.edgeSwipeWidth else { return }
                let from = Self.position(isOpen: isOpen, drag: drag, travel: travel)
                let opens = Self.opensAfterRelease(isOpen: isOpen, projected: value.predictedEndTranslation.width, travel: travel)
                // the finger's speed toward where the drawer will rest
                let target = opens ? travel : 0
                let toGo = RGesture.release(velocity: (target >= from ? 1 : -1) * value.velocity.width, distance: target - from)
                let spring = RMotion.sheetReleased(velocity: toGo)
                releasing = spring
                withAnimation(reduceMotion ? RMotion.standard(RNumber.motionDurationFast) : spring) {
                    drag = 0
                    isOpen = opens
                } completion: {
                    // the flick's spring and start speed belong to this release alone: a later change of
                    // `isOpen` (the button, VoiceOver's escape, a route) goes back to the plain spring
                    releasing = nil
                }
            }
    }
}
