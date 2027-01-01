//
//  PaywallPage.swift
//  PW.paywall, ON-12 "the plans are the buttons" (Paper p-J-0 22M4-0, approved "from approvals ·
//  decision 06"), on sample data. Top (22TP-0): the collapsed tease as a paused mini-player and the inky
//  "hear the rest, and one every week." Middle (22MR-0): six benefits that scroll when they don't fit
//  (22Q9-0 "benefits · scroll"). Thumb zone (22M5-0): a 64 fade to the canvas, the two plan buttons and
//  restore · privacy · terms. Founder, 26 Oct night: no "not now" (22ME-0) and no "yearly works out to…"
//  line (22MP-0): both removed, PAPER-UPDATE; the mini-player's play nudges the lit plan instead of
//  replaying. The thumb zone sits on the bottom safe area (§10).
//  PW.purchase (29 Dec): the plans are real. The look and layout are the founder's; added only what a real
//  purchase needs. Under the plans: one line of what just happened (a purchase in progress, a failure, waiting
//  for approval, another account's plan, restore's answer); then, only for a person who can still have it, the
//  trial in full ("one month free, then $199.99 a year. cancel anytime in settings.") and that plans renew.
//  Every amount is the store's, and the price on a plan button is larger and heavier than the trial line (App
//  Review 3.1.2). While the plans load, two quiet pills hold their place; when they can't be loaded the page
//  says so with "try again" and a way on, so nobody is held at a page that can't sell anything. Restore asks
//  Apple on its tap; privacy and terms open the legal site's pages (`LegalLinks`).
//  F330 (founder, 16 Nov: "the paywall should be better than this, and it should have an animation that loads up
//  into the top area"): the page builds up behind the first episode as it lands in the mini player. The headline
//  rides up with the player as one piece (on the simulator film a headline building by itself crossed the landing
//  player for a few frames); under it each benefit, then the plans rise into place one after another toward the top
//  (`PaywallBuild`), and each benefit's drawing comes alive once its row has landed. Opened any other way (a relaunch) it builds the same way
//  under the resting player. Reduce Motion: one short fade, the drawings at rest.
//
import SwiftUI

/// F330: the paywall's build-up, apart from the view so it can be tested.
enum PaywallBuild {
    /// How far below its place each part starts: it rises up into the top area.
    static let rise = RDimension.space8
    /// The benefits are the first parts, top to bottom, then the plans and the links. (The headline is no part: it
    /// belongs to the player above it and arrives with it.)
    static func benefit(_ index: Int) -> Int {
        index
    }

    static func plans(benefits: Int) -> Int {
        benefits
    }

    static func links(benefits: Int) -> Int {
        1 + benefits
    }

    /// When the build starts after the page appears: pulled up behind the collapsing sheet, part way through the
    /// collapse, so the parts arrive as the sheet lands in the mini player (one continuous move); otherwise at once.
    static func start(collapsing: Bool) -> Double {
        collapsing ? FirstEpisodeHandOver.collapseResponse / 2 : RNumber.motionDurationFast
    }

    /// Each part follows the one above it by one stagger.
    static func delay(part: Int) -> Double {
        Double(max(part, 0)) * RNumber.motionStagger
    }

    /// A part's rise: a settling spring with visible mass; with Reduce Motion one short fade, all together.
    static func animation(part: Int, reduceMotion: Bool) -> Animation {
        reduceMotion ? RMotion.standard(RNumber.motionDurationFast) : RMotion.settle.delay(delay(part: part))
    }

    /// How long after the build starts a benefit's drawing comes alive: once its row has landed.
    static func alive(benefit index: Int) -> Double {
        delay(part: benefit(index)) + RNumber.motionSpringSettleResponse
    }
}

private struct PaywallBuildPart: ViewModifier {
    let part: Int
    let built: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            // opacity and offset only: no blur is recomputed while the parts move, so the build holds 120 fps (F353)
            .opacity(built ? 1 : 0)
            .offset(y: built || reduceMotion ? 0 : PaywallBuild.rise)
            .animation(PaywallBuild.animation(part: part, reduceMotion: reduceMotion), value: built)
    }
}

struct PaywallPage: View {
    /// Where the page stands.
    enum Style: Equatable {
        /// ON-12: after the tease, under its mini player, on the canvas.
        case firstRun
        /// PW.everyone: risen as a sheet over what the person was doing. No mini player and no tease: a headline
        /// that says what a plan is for, a line that says their words are still here, and a close button. The
        /// sheet brings its own surface and side insets, so the page adds none.
        case over(Flows.PlanGate.Reason)
    }

    @State private var model: PaywallModel
    private let style: Style
    /// The sheet's close; nil in the first run, where there is no "not now".
    private let close: (() -> Void)?
    /// Held for stills and the nudge film: everything in place from the first frame.
    private let still: Bool
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.firstEpisodeCollapsing) private var collapsing

    @Environment(\.openURL) private var openURL
    private let legal = LegalLinks.main

    /// F330: the parts have been told to rise, and how many benefit drawings have come alive.
    @State private var built: Bool
    @State private var alive: Int

    init(model: PaywallModel, still: Bool = false, style: Style = .firstRun, close: (() -> Void)? = nil) {
        _model = State(initialValue: model)
        self.style = style
        self.close = close
        self.still = still
        _built = State(initialValue: still)
        _alive = State(initialValue: still ? Benefit.paper.count : 0)
    }

    var body: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                // accessibility text sizes: one scroll for the whole page, so nothing is cut or squeezed
                ScrollView {
                    VStack(spacing: RDimension.space0) {
                        top
                        benefitList
                        decision
                    }
                }
            } else {
                VStack(spacing: RDimension.space0) {
                    top
                    benefits
                    decision
                }
            }
        }
        .background(style == .firstRun ? RColor.backgroundCanvas.ignoresSafeArea() : nil)
        .task { await model.load() }
        .task { await build() }
        // one buzz when the plans fail to load, and one for each thing that went wrong after
        .rErrorHaptic(isFailing: Self.loadFailure(model.phase) != nil)
        .sensoryFeedback(trigger: model.notices) { _, _ in model.notice?.isError == true ? RHaptic.error : nil }
        // VoiceOver hears what the page is doing and what came of it
        .onChange(of: model.notices) {
            if let notice = model.notice {
                AccessibilityNotification.Announcement(notice.line).post()
            }
        }
        .onChange(of: model.busy) { _, busy in
            if let busy {
                AccessibilityNotification.Announcement(PaywallWords.busyLine(busy)).post()
            }
        }
        .onChange(of: model.phase) { _, phase in
            if let failure = Self.loadFailure(phase) {
                AccessibilityNotification.Announcement(PaywallWords.loadFailedLine(failure)).post()
            }
        }
        .accessibilityIdentifier("paywall")
    }

    /// The plans and the lines under them swap on the snappy spring; Reduce Motion: one short fade.
    private var swap: Animation {
        reduceMotion ? RMotion.standard(RNumber.motionDurationFast) : RMotion.snappy
    }

    /// F330: the parts rise one after another, then each benefit's drawing comes alive as its row lands.
    private func build() async {
        guard !built else { return }
        guard !reduceMotion else {
            alive = Benefit.paper.count
            built = true
            return
        }
        try? await Task.sleep(for: .seconds(PaywallBuild.start(collapsing: collapsing)))
        built = true
        var waited = 0.0
        for index in Benefit.paper.indices {
            let due = PaywallBuild.alive(benefit: index)
            try? await Task.sleep(for: .seconds(due - waited))
            waited = due
            alive = index + 1
        }
    }

    /// What the page is drawn on: the canvas in the first run, the sheet's raised surface over a page.
    private var surface: Color {
        style == .firstRun ? RColor.backgroundCanvas : RColor.backgroundRaised
    }

    /// The page's own side margin; none in a sheet, which insets its content itself.
    private var margin: CGFloat {
        style == .firstRun ? RDimension.spaceScreenMargin : RDimension.space0
    }

    @ViewBuilder private var top: some View {
        switch style {
        case .firstRun: teaseTop
        case let .over(reason): overTop(reason)
        }
    }

    /// PW.everyone: the top of the page over someone's work. The close button, then what a plan is for and that
    /// their words are still here. No mini player: there is no tease behind this page.
    private func overTop(_ reason: Flows.PlanGate.Reason) -> some View {
        VStack(alignment: .leading, spacing: RSpace.pair) {
            if let close {
                RIconButton(symbol: "chevron.down", label: "close", role: .sheetHeader, action: close)
                    .accessibilityIdentifier("paywall.close")
            }
            Text(reason.headline)
                .rText(.inkTitle)
                .foregroundStyle(RColor.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .rBalancedLines()
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityAddTraits(.isHeader)
            Text(reason.line)
                .rText(.textMd)
                .foregroundStyle(RColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.bottom, RDimension.space2)
    }

    // MARK: top (22TP-0)

    private var teaseTop: some View {
        VStack(alignment: .leading, spacing: RDimension.space6) {
            RMiniPlayer(
                title: model.tease.title,
                subline: model.tease.subline,
                artwork: RArtworkRecipes.weekly,
                phase: .paused,
                progress: model.tease.progress,
                open: nil,
                well: { model.nudge() },
                wellHint: Self.playHint,
                wellHaptic: Self.playTapPressHaptic
            )
            // change 49 (F276, 49-D): the tease's sheet collapses into this mini player (one object); the host
            // pulls the page up behind it (`firstEpisodeCollapse`)
            .firstEpisodeHandOverTarget()
            Text(Self.headline)
                .rText(.inkTitle)
                .foregroundStyle(RColor.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .rBalancedLines()
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityAddTraits(.isHeader)
        }
        .padding(.vertical, RDimension.space2)
        .padding(.horizontal, RDimension.spaceScreenMargin)
    }

    // MARK: middle (22MR-0 → 22Q9-0)

    private var benefitList: some View {
        VStack(spacing: RDimension.space1) {
            ForEach(Array(Benefit.paper.enumerated()), id: \.element.id) { index, benefit in
                BenefitRow(benefit: benefit, alive: alive > index)
                    .modifier(PaywallBuildPart(part: PaywallBuild.benefit(index), built: built))
            }
        }
        .padding(.horizontal, margin)
        .padding(.top, RDimension.space4)
    }

    /// The sheet holds its own margin, so the list runs out into it: a scroll view cuts at its edge, and the
    /// tilted tiles and their shadows reach a little past the column.
    private var bleed: CGFloat {
        style == .firstRun ? RDimension.space0 : RDimension.space4
    }

    private var benefits: some View {
        ScrollView {
            benefitList
                // room for the fade, so the last row can scroll clear of it
                .padding(.bottom, RDimension.space16)
                .padding(.horizontal, bleed)
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollIndicators(.hidden)
        .padding(.horizontal, -bleed)
        .frame(maxHeight: .infinity)
    }

    // MARK: thumb zone (22M5-0)

    private var decision: some View {
        VStack(spacing: RDimension.space3) {
            // the plans and the line about them are siblings in one group
            VStack(spacing: RSpace.item) {
                plans
                status
            }
            .modifier(PaywallBuildPart(part: PaywallBuild.plans(benefits: Benefit.paper.count), built: built))
            // no gap of its own: the links' 44 touch height already holds them off the terms
            VStack(spacing: RDimension.space0) {
                terms
                links
            }
            .modifier(PaywallBuildPart(part: PaywallBuild.links(benefits: Benefit.paper.count), built: built))
        }
        .animation(swap, value: model.phase)
        .animation(swap, value: model.busy)
        .animation(swap, value: model.notices)
        .padding(.horizontal, margin)
        .padding(.top, RDimension.space4)
        .background(surface)
        .overlay(alignment: .top) {
            // 22MQ-0: a 64 fade from nothing to the surface, above the zone, over the scrolling rows
            LinearGradient(colors: [surface.opacity(0), surface], startPoint: .top, endPoint: .bottom)
                .frame(height: RDimension.space16)
                .offset(y: -RDimension.space16)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    /// The two plan buttons; while they load, two quiet pills in their place; when they can't be loaded, why,
    /// "try again" and a way on.
    @ViewBuilder private var plans: some View {
        // side by side as Paper draws them; stacked at accessibility text sizes, so no price is cut
        // (the badge keeps its room above the lit plan either way)
        let pair = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: RDimension.space8))
            : AnyLayout(HStackLayout(spacing: RDimension.space3))
        if let offer = model.offer {
            pair {
                PlanButton(plan: offer.monthly, lit: false) { choose(.monthly) }
                PlanButton(plan: offer.yearly, lit: true, saving: offer.saving) { choose(.yearly) }
                    .rNudge(trigger: model.nudges)
            }
            .padding(.top, RDimension.space2)
            // one thing at a time: no second purchase while one is being made, confirmed or restored
            .disabled(model.busy != nil)
        } else if let failure = Self.loadFailure(model.phase) {
            VStack(alignment: .leading, spacing: RDimension.space0) {
                RErrorState(message: PaywallWords.loadFailedLine(failure)) {
                    Task { await model.retry() }
                }
                Button { model.carryOn() } label: {
                    Text(PaywallWords.carryOn)
                        .rText(.metaLine)
                        .foregroundStyle(RColor.textLabel)
                        .frame(minHeight: RDimension.sizeTouchTarget)
                        .contentShape(Rectangle())
                }
                .rPress(kind: .dim)
                .accessibilityIdentifier("paywall.carryOn")
            }
            .accessibilityIdentifier("paywall.loadFailed")
        } else {
            pair {
                ForEach(Self.planSlots, id: \.self) { _ in
                    RShape.pill
                        .fill(RColor.surfaceSkeleton)
                        .frame(maxWidth: .infinity)
                        .frame(height: RDimension.sizePlanButton)
                }
            }
            .padding(.top, RDimension.space2)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(PaywallWords.loadingPlans)
            .accessibilityIdentifier("paywall.loading")
        }
    }

    /// One line under the plans: what the page is doing, or what just happened.
    @ViewBuilder private var status: some View {
        if let busy = model.busy {
            HStack(spacing: RSpace.inside) {
                RSpinner(diameter: RDimension.sizeIconSmall - 2 * RDimension.sizeBorderRing)
                    .accessibilityHidden(true)
                Text(PaywallWords.busyLine(busy))
                    .rText(.metaLine)
                    .foregroundStyle(RColor.textLabel)
            }
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .combine)
            .rBlurReplace()
            .accessibilityIdentifier("paywall.busy")
        } else if let notice = model.notice {
            VStack(spacing: RSpace.pair) {
                Text(notice.line)
                    .rText(.metaLine)
                    .foregroundStyle(notice.isError ? RColor.statusDangerText : RColor.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                if let action = notice.action {
                    RPill(title: action, style: .raised) {
                        Task { await model.confirm() }
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .rBlurReplace()
            .accessibilityIdentifier("paywall.notice")
        }
    }

    /// What is charged and when: the trial in full for a person who can have it, and that plans renew.
    @ViewBuilder private var terms: some View {
        if let offer = model.offer {
            VStack(spacing: RDimension.space0) {
                ForEach(PaywallWords.terms(for: offer), id: \.self) { line in
                    Text(line)
                        .rText(.metaLine)
                        .foregroundStyle(RColor.textSecondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("paywall.terms")
        }
    }

    /// restore · privacy · terms (22MB-0, 22M9-0, 22M7-0). Restore asks Apple on its tap; privacy and terms
    /// open the legal site's pages.
    private var links: some View {
        // one row as drawn; stacked at accessibility text sizes so no word is cut
        let row = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: RDimension.space0))
            : AnyLayout(HStackLayout(spacing: RDimension.space2))
        return row {
            ForEach(Self.links, id: \.self) { word in
                linkWord(word)
            }
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private func linkWord(_ word: String) -> some View {
        let label = Text(word)
            .rText(.metaLine)
            .foregroundStyle(RColor.textLabel)
            .fixedSize()
            .padding(.horizontal, RDimension.space2)
            .frame(minHeight: RDimension.sizeTouchTarget)
            .contentShape(Rectangle())
        if word == Self.restore {
            Button {
                Task { await model.restore() }
            } label: { label }
                .rPress(kind: .dim)
                .disabled(model.busy != nil)
                .accessibilityLabel(Self.spokenLabel(for: word))
                .accessibilityIdentifier("paywall.restore")
        } else if let url = Self.url(for: word, in: legal) {
            Button { openURL(url) } label: { label }
                .rPress(kind: .dim)
                .accessibilityLabel(Self.spokenLabel(for: word))
                .accessibilityAddTraits(.isLink)
        } else {
            // the legal site isn't set in this build: the word stays, plainly not a link
            label
                .accessibilityLabel(word)
                .accessibilityValue(Self.notYet)
        }
    }

    private func choose(_ choice: PaywallModel.Choice) {
        Task { await model.choose(choice) }
    }

    static let headline = "hear the rest, and one every week."
    /// PW-Q9 (founder, 27 Oct): what VoiceOver hears after "play" on the little player, since a tap
    /// nudges the lit plan instead of playing.
    static let playHint = "the rest comes with a plan"
    /// The little player's play gives ONE haptic per tap: the nudge's selection haptic at its peak.
    /// So the well's own press haptic is off here (nil), or a tap would give two.
    static let playTapPressHaptic: SensoryFeedback? = nil
    static let restore = "restore"
    static let links = [restore, "privacy", "terms"]
    static let notYet = "not available yet"
    /// The two pills that hold the plans' place while they load.
    static let planSlots = [PaywallModel.Choice.monthly, .yearly]

    /// The failure when the plans didn't load; nil in every other phase.
    static func loadFailure(_ phase: PaywallModel.Phase) -> Flows.Failure? {
        if case let .loadFailed(failure) = phase {
            return failure
        }
        return nil
    }

    static func url(for word: String, in legal: LegalLinks) -> URL? {
        switch word {
        case "privacy": legal.privacy
        case "terms": legal.terms
        default: nil
        }
    }

    static func spokenLabel(for word: String) -> String {
        switch word {
        case restore: "restore purchases"
        case "privacy": "privacy policy"
        case "terms": "terms of use"
        default: word
        }
    }
}

#if DEBUG
#Preview("paywall") { PaywallPage(model: PaywallModel(paywall: SamplePaywall()) { _ in }) }
#endif
