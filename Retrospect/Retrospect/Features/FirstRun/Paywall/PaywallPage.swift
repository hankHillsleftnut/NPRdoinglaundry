//
//  PaywallPage.swift
//  PW.paywall, ON-12 "the plans are the buttons" (Paper p-J-0 22M4-0, approved "from approvals ·
//  decision 06"), on sample data. Top (22TP-0): the collapsed tease as a paused mini-player and the inky
//  "hear the rest, and one every week." Middle (22MR-0): six benefits that scroll when they don't fit
//  (22Q9-0 "benefits · scroll"). Thumb zone (22M5-0): a 64 fade to the canvas, the two plan buttons and
//  restore · privacy · terms. Founder, 26 Oct night: no "not now" (22ME-0) and no "yearly works out to…"
//  line (22MP-0): both removed, PAPER-UPDATE; restore/privacy/terms do nothing yet; the mini-player's
//  play nudges the lit plan instead of replaying. The thumb zone sits on the bottom safe area (§10).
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
    @State private var model: PaywallModel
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

    init(model: PaywallModel, still: Bool = false) {
        _model = State(initialValue: model)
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
        .background(RColor.backgroundCanvas.ignoresSafeArea())
        .task { await model.load() }
        .task { await build() }
        .accessibilityIdentifier("paywall")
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

    // MARK: top (22TP-0)

    private var top: some View {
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
        .padding(.horizontal, RDimension.spaceScreenMargin)
        .padding(.top, RDimension.space4)
    }

    private var benefits: some View {
        ScrollView {
            benefitList
                // room for the fade, so the last row can scroll clear of it
                .padding(.bottom, RDimension.space16)
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollIndicators(.hidden)
        .frame(maxHeight: .infinity)
    }

    // MARK: thumb zone (22M5-0)

    private var decision: some View {
        VStack(spacing: RDimension.space3) {
            if let offer = model.offer {
                // side by side as Paper draws them; stacked at accessibility text sizes, so no price is cut
                // (the badge keeps its room above the lit plan either way)
                let pair = dynamicTypeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(spacing: RDimension.space8))
                    : AnyLayout(HStackLayout(spacing: RDimension.space3))
                pair {
                    PlanButton(plan: offer.monthly, lit: false) { choose(.monthly) }
                    PlanButton(plan: offer.yearly, lit: true, saving: offer.saving) { choose(.yearly) }
                        .rNudge(trigger: model.nudges)
                }
                .padding(.top, RDimension.space2)
                .modifier(PaywallBuildPart(part: PaywallBuild.plans(benefits: Benefit.paper.count), built: built))
            }
            links
                .modifier(PaywallBuildPart(part: PaywallBuild.links(benefits: Benefit.paper.count), built: built))
        }
        .padding(.horizontal, RDimension.spaceScreenMargin)
        .padding(.top, RDimension.space4)
        .background(RColor.backgroundCanvas)
        .overlay(alignment: .top) {
            // 22MQ-0: a 64 fade from nothing to the canvas, above the zone, over the scrolling rows
            LinearGradient(colors: [RColor.backgroundCanvas.opacity(0), RColor.backgroundCanvas], startPoint: .top, endPoint: .bottom)
                .frame(height: RDimension.space16)
                .offset(y: -RDimension.space16)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    /// restore · privacy · terms (22MB-0, 22M9-0, 22M7-0): drawn, inert (DECISIONS 7; PW-Q5 A).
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
        if let url = Self.url(for: word, in: legal) {
            Button { openURL(url) } label: { label }
                .buttonStyle(.plain)
                .accessibilityLabel(Self.spokenLabel(for: word))
                .accessibilityAddTraits(.isLink)
        } else {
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
    static let links = ["restore", "privacy", "terms"]
    /// The words that stay inert (restore); privacy and terms open their URL when the plist has one.
    static let inertLinks = ["restore"]
    static let notYet = "not available yet"

    static func url(for word: String, in legal: LegalLinks) -> URL? {
        switch word {
        case "privacy": legal.privacy
        case "terms": legal.terms
        default: nil
        }
    }

    static func spokenLabel(for word: String) -> String {
        switch word {
        case "privacy": "privacy policy"
        case "terms": "terms of use"
        default: word
        }
    }
}

#if DEBUG
#Preview("paywall") { PaywallPage(model: PaywallModel(paywall: SamplePaywall()) { _ in }) }
#endif
