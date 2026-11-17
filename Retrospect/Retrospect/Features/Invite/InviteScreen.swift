//
//  InviteScreen.swift
//  PI1, the invite gate. Signed out with a link: the promise ("priya kept a place for you.") and Sign
//  in with Apple. With no code, signed in or out (change 39: signed out, this is the first screen): the
//  ticket takes a typed one, or the person joins the waitlist; signed out, a live code becomes the promise
//  and "already a member? sign in" sits under the tiles. A used or expired code prints with that on its stub, and nobody meets a dead end: every
//  refusal offers the waitlist. Layout from Paper round 2 (T1, T-alt; board `2HXA-0`), 24 margins, 20
//  on SE. The page owns nothing but looks: `InviteModel` owns what is true.
//
//  PI2 (M14) lives on the same page: a usable code prints out of the slot, the person tears it along the
//  perforation, the stub drops clear and it reads "you're in". One ticket instance throughout.
//
import AuthenticationServices
import SwiftUI

struct InviteScreen: View {
    @Bindable var model: InviteModel
    /// The sample launcher plays the sign-in on a tap (Apple's sheet can't run on invented data).
    var sampleTaps = false

    @State private var stage: InviteStageController
    @State private var toast: RToastItem?
    @State private var whoosh = TicketWhoosh()
    /// The page's bottom safe-area inset as laid out (see `bottomPadding`).
    @State private var bottomInset: CGFloat = 0
    @FocusState private var typing: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.rCompactHeight) private var compact
    @Environment(\.colorScheme) private var scheme
    @Environment(\.scenePhase) private var scenePhase

    /// Paper T1 `2I01-0`, on the 874-tall artboard: the words block starts 200 down, is 300 tall with its
    /// contents bottom-aligned 32 above the slot; the same shares of the screen on any height.
    private static let promiseTopShare: CGFloat = 200.0 / 874.0 // literal-ok: Paper T1 `2I01-0`
    /// The ticket's own coordinate space, declared on the stage and read by the tear drag.
    static let ticketSpace = "ticket"
    private static let promiseBlockShare: CGFloat = 300.0 / 874.0 // literal-ok: Paper T1 `2IGY-0`
    /// Paper T-alt `2ISE-0` / T5 `2IN3-0`: the ticket's top edge, from the screen's top.
    static let ticketTop: CGFloat = 104 // literal-ok: Paper stage padding-top 104

    init(model: InviteModel, sampleTaps: Bool = false, printStill: CGFloat? = nil, tear: CGFloat = 0) {
        self.model = model
        self.sampleTaps = sampleTaps
        _stage = State(initialValue: InviteStageController(model: model, printStill: printStill, tear: tear))
    }

    private var margin: CGFloat {
        compact ? RDimension.space5 : RDimension.spaceScreenMargin
    }

    private enum Layout { case promise, ticket, paused, empty }

    private var layout: Layout {
        switch model.phase {
        case .promise, .signingIn, .waiting: .promise
        case .typed, .printing, .ready, .sealing, .torn, .youreIn, .refused: .ticket
        case .suspended: .paused
        case .alreadyIn: .empty
        }
    }

    var body: some View {
        RSheetHost {
            ZStack {
                RInviteWallpaper()
                page
            }
            .safeAreaInset(edge: .bottom, spacing: RDimension.space0) { bottomZone }
            // the bottom inset the page is actually laid out with: 0 while the sheet host lays it under the
            // home indicator (main today), the indicator's 34 once the host keeps to the safe area (#200)
            .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.bottom } action: { bottomInset = $0 }
            // the full detent: at medium the keyboard (typing a note) pushed the sheet's words up over the
            // page behind and cut "cancel", and SE cut the line to "when there'…"
            .rSheet(isPresented: sheetBinding, detent: .full) { InviteWaitlistSheet(model: model) }
            .rToast($toast, bottomInset: RDimension.space4)
        }
        // The sheet host clips the page to its safe area, which left a white band under the status
        // bar; the same wallpaper behind it fills the band (seamless: both span the whole screen),
        // and shows round the page when the waitlist sheet makes it recede.
        .background { RInviteWallpaper() }
        .animation(RMotion.standard(RNumber.motionDurationSlow), value: model.phase)
        .animation(RMotion.standard(RNumber.motionDurationBase), value: model.notice)
        .animation(RMotion.standard(RNumber.motionDurationBase), value: model.waitlist)
        // change 41 · F214: a paper click per hole as the finger runs the perforation
        .sensoryFeedback(RHaptic.tearTick, trigger: stage.ticks)
        .sensoryFeedback(RHaptic.select, trigger: stage.landings)
        // TEAR.motion: a paper click per hole, the rip on the snap frame, a soft tap as the stub lands
        .sensoryFeedback(RHaptic.tearTick, trigger: stage.clicks)
        // the crisper snap as the stub separates (the redeem answered: the tear is real), once per tear
        .sensoryFeedback(RHaptic.rip, trigger: stage.rips)
        .sensoryFeedback(RHaptic.tearLand, trigger: stage.stubLandings)
        // change 41 · F214: "you're in" is a calm success
        .sensoryFeedback(RHaptic.confirm, trigger: model.reveals)
        .sensoryFeedback(RHaptic.warning, trigger: model.warnings)
        .sensoryFeedback(RHaptic.confirm, trigger: model.confirms)
        .onChange(of: model.phase, initial: true) { old, new in
            stage.phaseChanged(reduceMotion: reduceMotion)
            if new == .alreadyIn {
                toast = RToastItem(message: InviteModel.alreadyInToast, symbol: "checkmark")
                model.onFinish()
            }
            if new == .typed, old != .typed {
                typing = true
            } else if new != .typed {
                typing = false
            }
            if new == .ready, old == .typed {
                announce("code accepted. swipe along the line to tear, or use the tear action.")
            }
            if new == .promise, old == .typed {
                // a code typed signed out is live (change 39): the page is new, and says who kept the place
                announce("code accepted. \(model.promiseTitle) \(model.promiseLine)")
            }
            if new == .torn {
                whoosh.play() // change 41 (F214): the ticket rises and the stub lands
            }
            if new == .youreIn, old == .torn || old == .sealing {
                announce("it's yours. you're in.")
            }
            // a link's refused or waiting check speaks on arrival (a tear's refusal speaks through `warnings`)
            if old != .sealing, new != old, model.isRefusedOrWaiting, let words = model.spokenFailure {
                announce(words)
            }
        }
        .onChange(of: scenePhase) { _, now in
            if now != .active {
                stage.dragCancelled()
                stage.holdReleased(completed: false)
            }
            if now == .active {
                stage.finishPrintNow()
                Task { await model.retry() }
            }
        }
        // every failure is said as well as felt, each time (a second wrong code in a row too)
        .onChange(of: model.warnings) { announceFailure() }
        .onChange(of: model.wrongCodes) { announceFailure() }
        .onChange(of: model.unconfirmedCodes) { announceFailure() }
        // an 8 the server quietly refused is said too (the words show; nothing shakes)
        .onChange(of: model.quietRefusals) { announceFailure() }
        .accessibilityIdentifier("screen.PI1")
    }

    private var sheetBinding: Binding<Bool> {
        Binding(
            get: { [.sheet, .joining, .failed].contains(model.waitlist) },
            set: {
                if !$0 {
                    model.closeWaitlist()
                }
            }
        )
    }

    // MARK: The page

    private var page: some View {
        GeometryReader { proxy in
            ScrollView {
                Group {
                    switch layout {
                    case .promise: promiseColumn(page: proxy)
                    case .ticket: ticketColumn(page: proxy)
                    case .paused: pausedColumn(page: proxy)
                    case .empty: Color.clear
                    }
                }
                .padding(.horizontal, margin)
                .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollDismissesKeyboard(.interactively)
        }
    }

    // MARK: T1 · the promise

    private func promiseColumn(page: GeometryProxy) -> some View {
        let screen = page.size.height + page.safeAreaInsets.top + page.safeAreaInsets.bottom
        return VStack(spacing: RDimension.space0) {
            // F363 (founder 16 Nov, "Everything should be left-aligned"): the gate's words sit on the leading margin
            VStack(alignment: .leading, spacing: RDimension.space2) {
                if let label = model.promiseLabel {
                    Text(label)
                        .rText(.labelMedium)
                        .foregroundStyle(RColor.textLabel)
                        .rBlurReplace()
                }
                Text(model.promiseTitle)
                    .rText(.inviteTitle)
                    .foregroundStyle(RColor.textPrimary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                    .id(model.promiseTitle)
                    .rBlurReplace()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.bottom, RDimension.space8)
            .frame(height: screen * Self.promiseBlockShare, alignment: .bottomLeading)
            // 20 wider than the ticket, so it overhangs the margins evenly: centred in an overlay
            Color.clear
                .frame(height: RPrinterSlot.bar)
                .overlay(alignment: .top) { RPrinterSlot(ticketWidth: ticketWidth(page: page.size.width), state: .rest).fixedSize() }
            promiseLineView
                .padding(.top, RDimension.space6)
        }
        .padding(.top, max(screen * Self.promiseTopShare - page.safeAreaInsets.top, RDimension.space0))
        .rAppear()
    }

    // MARK: T-alt · the ticket

    private func ticketWidth(page: CGFloat) -> CGFloat {
        page - 2 * margin // literal-ok: two margins
    }

    private func geometry(page: CGFloat) -> TicketGeometry {
        TicketGeometry(width: min(ticketWidth(page: page), RDimension.layoutSheetMaxWidth), compact: compact)
    }

    private func ticketColumn(page: GeometryProxy) -> some View {
        let fallen = model.phase == .torn || model.phase == .youreIn
        let underStub = TicketStage.wordsGap(geometry(page: page.size.width))
        return VStack(spacing: RDimension.space0) {
            ticketStage(width: page.size.width)
                .padding(.top, Self.ticketTopPadding(
                    phase: model.phase, fallen: fallen, compact: compact, safeTop: page.safeAreaInsets.top,
                    spare: page.size.height - geometry(page: page.size.width).height
                ))
            // #39: the system Paste button, offered when the pasteboard may hold the invite link or code
            InvitePasteOffer(model: model)
            if hasCaption {
                // under a fallen stub ("it's yours.") the words start where "you're in" will: clear of its low corner
                captionBlock
                    .padding(.top, fallen ? underStub : RDimension.space6)
                    // change 41: the words make way for the curling stub (transform only), never under the paper
                    .offset(y: model.phase == .ready || model.phase == .sealing
                        ? TicketStage.hang(geometry(page: page.size.width), progress: stage.tearProgress) : 0)
            }
            if fallen {
                youreInWords
                    .padding(.top, underStub)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func ticketStage(width: CGFloat) -> some View {
        #if DEBUG
        InviteTypingProbe.page += 1
        #endif
        let geometry = geometry(page: width)
        let fallen = model.phase == .torn || model.phase == .youreIn
        // the tear's clock runs only while the paper moves
        return TimelineView(.animation(minimumInterval: nil, paused: !stage.moving)) { context in
            ticketView(geometry, fallen: fallen)
                .onChange(of: context.date) { stage.advanceTear() }
        }
        .onChange(of: geometry.width, initial: true) { stage.placeTear(geometry, reduceMotion: reduceMotion) }
        .onChange(of: reduceMotion) { stage.placeTear(geometry, reduceMotion: reduceMotion) }
        .animation(RMotion.settle, value: fallen)
        .overlay(alignment: .bottom) { slotOverlay(geometry) }
        .overlay(alignment: .topLeading) { holdFill(geometry) }
        .overlay(alignment: .topLeading) { handleLayer(geometry) }
        .overlay(alignment: .topLeading) { codeEntry(geometry) }
        // the tear drag reads its finger here: x from the left notch, y from the ticket's top (an
        // undeclared name falls back to global coordinates, which put every drag 44pt+ off the line)
        .coordinateSpace(.named(Self.ticketSpace))
        .rShake(trigger: model.wrongCodes)
        .accessibilityActions {
            // only offered when it can work: outside .ready the action would do nothing, silently
            if stage.canTear {
                Button("tear ticket") { Task { await stage.tearByAction() } }
            }
        }
        .frame(width: geometry.width)
    }

    /// The slot at the ticket's lip while it prints, with the bend where the paper curls in.
    private func slotOverlay(_ geometry: TicketGeometry) -> some View {
        let showing = stage.slotPrinting && stage.printProgress < 1
        return ZStack(alignment: .bottom) {
            RPrinterBend()
                .frame(width: geometry.width)
                .offset(y: -RDimension.space2)
                .opacity(showing && stage.printProgress < 0.9 ? 1 : 0) // literal-ok: the band leaves as the print nears its end
            RPrinterSlot(ticketWidth: geometry.width, state: .printing)
                .offset(y: RPrinterSlot.mouth - RDimension.space2)
        }
        .opacity(showing ? 1 : 0)
        .animation(RMotion.exit(RNumber.motionDurationBase), value: showing)
        .allowsHitTesting(false)
    }

    /// The handle on the left notch, riding the tear point. Its gesture lives here, outside the tilt.
    @ViewBuilder private func handleLayer(_ geometry: TicketGeometry) -> some View {
        let available = model.phase == .ready || model.phase == .sealing
        RTicketHandle(held: stage.held)
            .offset(x: stage.handleX(width: geometry.width) - RDimension.sizeTouchTarget / 2, y: geometry.perforationY - RDimension.sizeTouchTarget / 2)
            .gesture(reduceMotion ? nil : tearDrag(geometry))
            .simultaneousGesture(reduceMotion ? holdGesture : nil)
            .opacity(available ? 1 : 0)
            .allowsHitTesting(model.phase == .ready)
            .accessibilityHidden(true)
            .animation(RMotion.standard(RNumber.motionDurationBase), value: available)
    }

    /// The typed ticket's live tiles and the hidden field under them: its own view, so a keystroke redraws
    /// the tiles and never this page (change 40).
    @ViewBuilder private func codeEntry(_ geometry: TicketGeometry) -> some View {
        if model.phase == .typed {
            InviteCodeEntry(model: model, geometry: geometry, typing: $typing)
                .transition(.identity)
        }
    }

    // MARK: Words under the ticket

    private var captionBlock: some View {
        VStack(alignment: .leading, spacing: RDimension.space1) {
            // change 41: one slot for the caption, the old line gone before the new one comes ("it's yours
            // to take" and "keep going." no longer print over each other as the tear starts)
            ZStack(alignment: .leading) {
                if let caption = model.caption {
                    Text(caption)
                        .rText(.body)
                        .foregroundStyle(RColor.textSecondary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .id(caption)
                        .transition(Self.handOver)
                        .accessibilityIdentifier("invite.caption")
                }
            }
            if let sub = model.subcaption {
                Text(sub)
                    .rText(.body)
                    .foregroundStyle(RColor.textSecondary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .rBlurReplace()
            }
            if let hint = model.hint {
                // Paper T-alt `2ISF-0`: caption and hint 4 apart (the block's own gap)
                hintPill(hint)
                    .transition(Self.handOver)
            }
            if model.offersCheckBySignIn {
                // f190: the code stays on the tiles; signing in lets the real check decide
                RButton(title: InviteModel.checkBySignInAction, variant: .text) { Task { await model.checkBySignIn() } }
                    .padding(.leading, -RDimension.space3) // F363: the link's words on the leading edge, not its padding
                    .accessibilityIdentifier("invite.checkBySignIn")
            }
            if model.waitlistPlace == .link {
                RButton(title: InviteModel.waitlistAction, variant: .text) { model.openWaitlist() }
                    .padding(.leading, -RDimension.space3) // F363: the link's words on the leading edge, not its padding
                    .accessibilityIdentifier("invite.waitlist")
            }
            if model.offersMemberSignIn {
                // F178: quiet, under the code boxes; the existing text link (as a refusal's waitlist link)
                RButton(title: InviteModel.memberAction, variant: .text) { model.memberSignIn() }
                    .padding(.leading, -RDimension.space3) // F363: the link's words on the leading edge, not its padding
                    .accessibilityIdentifier("invite.member")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var youreInWords: some View {
        VStack(alignment: .leading, spacing: RDimension.space2) {
            if model.phase == .youreIn {
                Text(model.youreInTitle)
                    .rText(.inviteTitle)
                    .foregroundStyle(RColor.textPrimary)
                    .multilineTextAlignment(.leading)
                    .accessibilityAddTraits(.isHeader)
                    .rAppear()
                Text(model.youreInLine)
                    .rText(.body)
                    .foregroundStyle(RColor.textSecondary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .rAppear(index: 1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.bottom, RDimension.space6)
    }

    // MARK: Suspended

    private func pausedColumn(page: GeometryProxy) -> some View {
        let screen = page.size.height + page.safeAreaInsets.top + page.safeAreaInsets.bottom
        return Text(InviteModel.pausedTitle)
            .rText(.inkCard)
            .foregroundStyle(RColor.textPrimary)
            .multilineTextAlignment(.leading)
            .accessibilityAddTraits(.isHeader)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, screen * Self.promiseTopShare)
            .rAppear()
            .accessibilityIdentifier("invite.paused")
    }

    // MARK: The bottom zone

    @ViewBuilder private var bottomZone: some View {
        switch layout {
        case .promise: promiseBottom
        case .ticket: ticketBottom
        case .paused, .empty: EmptyView()
        }
    }

    private var promiseBottom: some View {
        VStack(spacing: RDimension.space3) {
            if !isWaiting {
                RSignInButtons(
                    state: model.phase == .signingIn ? .pending : (model.isOnline ? .rest : .disabled(reason: "connect to sign in")),
                    onRequest: model.prepareApple,
                    onCompletion: { result in Task { await model.appleFinished(result) } }
                )
                .overlay {
                    if sampleTaps, model.phase == .promise {
                        Color.clear.contentShape(Rectangle())
                            .onTapGesture { Task { await model.appleFinished(.failure(SampleSignInTap())) } }
                    }
                }
                .accessibilityIdentifier("invite.apple")
                Text(InviteModel.legal)
                    .rText(.label)
                    .foregroundStyle(RColor.textLabel)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.horizontal, margin)
        .padding(.bottom, bottomPadding)
        .transition(.opacity)
    }

    private var isWaiting: Bool {
        if case .waiting = model.phase {
            true
        } else {
            false
        }
    }

    @ViewBuilder private var ticketBottom: some View {
        if model.phase == .youreIn, model.beginVisible {
            RButton(title: "begin") { model.begin() }
                .padding(.horizontal, margin)
                // Paper T5 `2IMI-0`: 40 from the screen's edge, clear of the home indicator (was 16 from it)
                .padding(.bottom, bottomPadding)
                .transition(.blurReplace)
                .accessibilityIdentifier("invite.begin")
        } else if Self.showsWaitlistFoot(model.waitlistPlace, typing: typing) {
            // founder, 26 Oct: the waitlist is a secondary button at the foot, where "one use · yours alone" was
            waitlistFoot
        } else if let footer = model.footer, !typing { // the footer gives way to the keyboard: above it, it would sit on the caption
            Text(footer)
                .rText(.metaLine) // Paper `2IRU-0`: Geist 12, leading snug, no tracking
                .foregroundStyle(RColor.textLabel)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, margin)
                .padding(.bottom, bottomPadding)
                .id(footer)
                .rBlurReplace()
        }
    }

    private func announce(_ words: String) {
        AccessibilityNotification.Announcement(words).post()
    }

    private func announceFailure() {
        if let words = model.spokenFailure {
            announce(words)
        }
    }
}

/// Stands in for Apple's result when the launcher plays the sign-in on sample data.
struct SampleSignInTap: Error {}

/// Layout values read from Paper, kept out of the struct body.
extension InviteScreen {
    /// Paper T1/T-alt/T5: the bottom zone ends 40 above the screen's edge, whatever the host does with
    /// the home indicator: the inset the page is laid out with counts toward the 40 (16 on SE, which has
    /// none). Never a fixed number standing in for the inset (plan-screens §10).
    var bottomPadding: CGFloat {
        compact ? RDimension.space4 : max(RDimension.space10 - bottomInset, RDimension.space1)
    }

    /// The foot gives way to the keyboard, as the footer always did on main: above it, it would sit on the
    /// pill and on a wrong code's words. It comes back when the keyboard goes (a scroll or a tap away).
    static func showsWaitlistFoot(_ place: InviteModel.WaitlistPlace?, typing: Bool) -> Bool {
        place == .foot && !typing
    }

    /// Paper T5 draws nothing between the fallen stub and "you're in": an empty caption block takes no room.
    var hasCaption: Bool {
        model.caption != nil || model.subcaption != nil || model.hint != nil || model.waitlistPlace == .link
            || model.offersMemberSignIn || model.offersCheckBySignIn
    }
}

/// The typed ticket's small words and its foot, kept out of the struct body.
extension InviteScreen {
    private func hintPill(_ text: String) -> some View {
        Text(text)
            .rText(.pillAction) // Paper `2ISJ-0`: Geist 12 medium, leading snug, no tracking
            .foregroundStyle(RColor.textSecondary)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, RDimension.space3)
            .padding(.vertical, RDimension.space1) // only shows when large text wraps it (one line sits inside 32)
            .frame(minHeight: RDimension.sizeControlSmall)
            .rWash()
            .id(text)
    }

    private var waitlistFoot: some View {
        RButton(title: InviteModel.waitlistAction, variant: .secondary) { model.openWaitlist() }
            // the shared pill holds one line: at the largest text sizes the words shrink to fit, never cut ("join t…" at AX3)
            .minimumScaleFactor(0.6) // literal-ok: the smallest the label may shrink, accessibility sizes only
            .padding(.horizontal, margin)
            .padding(.bottom, bottomPadding)
            .transition(.blurReplace)
            .accessibilityIdentifier("invite.waitlist")
    }
}

/// The tear and hold gestures, kept out of the struct body.
extension InviteScreen {
    /// Reduce Motion: the 0.6 s hold fills along the tear line from the left, so the wait is seen
    /// (it empties again when the finger lifts early).
    @ViewBuilder private func holdFill(_ geometry: TicketGeometry) -> some View {
        if reduceMotion {
            RShape.pill
                .fill(RColor.glowPrimaryGradientBottom)
                .frame(width: geometry.width * stage.holdProgress, height: RDimension.sizeBorderRing)
                .offset(y: geometry.perforationY - RDimension.sizeBorderRing / 2)
                .opacity(stage.holdProgress > 0 ? 1 : 0)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    private func tearDrag(_ geometry: TicketGeometry) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.ticketSpace))
            .onChanged { value in
                stage.dragChanged(x: value.location.x, dy: value.location.y - geometry.perforationY, width: geometry.width)
            }
            .onEnded { value in
                stage.dragEnded(x: value.location.x, velocity: value.velocity.width, width: geometry.width)
            }
    }

    /// Reduce Motion: a touch starts the 0.6 s hold (the controller completes it itself); lifting early empties it.
    private var holdGesture: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { _ in stage.holdBegan() }
            .onEnded { _ in stage.holdReleased(completed: false) }
    }
}

/// The ticket the stage draws, kept out of the struct body.
extension InviteScreen {
    /// One TicketStage for every phase; the tear's frame comes from the stage controller's physics.
    func ticketView(_ geometry: TicketGeometry, fallen: Bool) -> TicketStage {
        TicketStage(
            geometry: geometry,
            face: model.face,
            // while typing, the tiles are `InviteCodeEntry`'s: the page never reads the code a key changes
            tiles: model.phase == .typed ? "" : model.shownTiles,
            date: model.stubDate,
            label: model.stubLabel,
            liveTiles: model.phase == .typed,
            tearProgress: stage.holdProgress > 0 && reduceMotion ? 0 : stage.tearProgress,
            stub: fallen ? .fallen : .joined,
            printProgress: stage.printProgress,
            reduceMotion: reduceMotion,
            tear: stage.tearFrame
        )
    }
}
