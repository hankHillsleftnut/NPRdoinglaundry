//
//  SetupRecapCard.swift
//  FH.home: the first home card, "here's what we learned about you" (founder, 5 Nov; Paper ON-13 1FJ6-0's
//  shell). A raised card (background.raised, radius.card; top light, 0.5 hairline, contact 0 1 2, cast
//  0 10 24 −12), padded spacing-5 with spacing-3 between: the header (Geist text-sm medium, text.label), the
//  welcome ("welcome, sam.", inky title) with its one sentence, then everything Retro has learned, area by
//  area, once it is read (nothing is invented, and nothing before it loads). Tapping it opens the You tab.
//  VoiceOver: the header is its own heading; the welcome and the learned lines are one element under it,
//  a button to You when the card opens it.
//  F331 (founder, 16 Nov: "the welcome card should have some beautiful animation that comes in"): the first time
//  first home is seen after the paywall, the card rises into place and settles (from a step below, soft and a
//  little small, on the settling spring), its lines following one after another, and then the seal is stamped
//  onto its corner with its haptic. Once: never again on a tab change or a later launch (`FirstDayEntrance`).
//  Reduce Motion: the card fades in where it rests and the seal is just there.
//  F345: what Retro learned is a short letter (`FirstDayLetter`): repeats are dropped, and a letter longer than the
//  card's letter size scrolls inside it.
//
import SwiftUI

extension RTextStyle {
    /// A learned line (Paper 1FJB-0: --font-display-inky, --text-body, ink-card, --tracking-card, --leading-snug).
    static let recapLine = RTextStyle(
        family: .inky(axis: -10),
        size: RDimension.fontSizeBody,
        weight: .regular,
        tracking: RNumber.fontTrackingCard,
        leading: RTextStyle.body.leading,
        relativeTo: .body
    )
    /// The card's header (Paper 1FJE-0 / 1FJD-0: --font-label, --text-sm, leading snug, no tracking).
    static let recapHeader = RTextStyle(
        family: .label,
        size: RDimension.fontSizeSm,
        weight: .medium,
        tracking: RNumber.fontTrackingNone,
        leading: RTextStyle.body.leading,
        relativeTo: .caption
    )
}

/// F331: the welcome card's entrance, apart from the view so it can be tested.
enum FirstDayEntrance {
    /// A beat after the page is up, so the card arrives on a still page.
    static let beat = RNumber.motionDurationSlow
    /// The card's lines follow it, one stagger apart, from the header down.
    static func lineDelay(_ index: Int) -> Double {
        RNumber.motionDurationFast + Double(max(index, 0)) * RNumber.motionStagger
    }

    /// The seal is stamped once the card has settled and its lines are in.
    static let sealAfter = beat + RNumber.motionSpringSettleResponse + RNumber.motionDurationSlow
    /// The seal's own wait when the card was already there.
    static let sealAtRest = RNumber.motionDurationSlow * 2

    /// It plays only on the hand-off from the first run, and only the first time the card is shown.
    static func plays(arrives: Bool, already: Bool) -> Bool {
        arrives && !already
    }

    /// The card before it arrives: a step below its place, soft, a little small; with Reduce Motion only faint.
    static func pose(waiting: Bool, reduceMotion: Bool) -> RRisePose {
        guard waiting else { return .rest }
        return reduceMotion ? RRisePose.below.withoutMotion : .below
    }

    static func rise(reduceMotion: Bool) -> Animation {
        reduceMotion ? RMotion.standard(RNumber.motionDurationSlow) : RMotion.settle
    }

    static func line(_ index: Int, reduceMotion: Bool) -> Animation {
        reduceMotion ? RMotion.standard(RNumber.motionDurationSlow) : RMotion.standard(RNumber.motionDurationSlow * 2).delay(lineDelay(index))
    }

    static func sealWait(entering: Bool) -> Double {
        entering ? sealAfter : sealAtRest
    }
}

/// One of the card's lines on its way in: it rises a little and sharpens, after the card.
private struct FirstDayEntranceLine: ViewModifier {
    let index: Int
    let waiting: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .opacity(waiting ? 0 : 1)
            .offset(y: waiting && !reduceMotion ? RDimension.motionAppearRise : 0)
            .blur(radius: waiting && !reduceMotion ? RDimension.motionAppearBlurFrom : 0)
            .animation(FirstDayEntrance.line(index, reduceMotion: reduceMotion), value: waiting)
    }
}

struct SetupRecapCard: View {
    let name: String?
    let learned: FirstDayLearned
    var openYou: (() -> Void)?
    /// F331: this showing plays the entrance (decided once, when the card is made).
    private let entering: Bool
    @State private var waiting: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// `arrives`: the hand-off from the first run in this launch (the host's `celebrate`).
    init(name: String?, learned: FirstDayLearned, openYou: (() -> Void)? = nil, arrives: Bool = false) {
        self.name = name
        self.learned = learned
        self.openYou = openYou
        let entering = FirstDayEntrance.plays(arrives: arrives, already: learned.welcomed)
        self.entering = entering
        _waiting = State(initialValue: entering)
    }

    var body: some View {
        let pose = FirstDayEntrance.pose(waiting: waiting, reduceMotion: reduceMotion)
        card
            .scaleEffect(pose.scale, anchor: .top)
            .blur(radius: pose.blur)
            .opacity(pose.opacity)
            .offset(y: pose.offsetY)
            .task {
                guard waiting else { return }
                // once: a tab change or a rebuilt page finds the card already there
                learned.welcomed = true
                try? await Task.sleep(for: .seconds(FirstDayEntrance.beat))
                withAnimation(FirstDayEntrance.rise(reduceMotion: reduceMotion)) { waiting = false }
            }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: RDimension.space3) {
            // its own header element, so VoiceOver's headings rotor finds the card (A3)
            Text(FirstDay.recapTitle)
                .rText(.recapHeader)
                .foregroundStyle(RColor.textLabel)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityAddTraits(.isHeader)
                .modifier(FirstDayEntranceLine(index: 0, waiting: waiting))
            details
        }
        .padding(RDimension.space5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RColor.backgroundRaised, in: RShape.rect(RDimension.radiusCard))
        .rBoxShadows(RElevation.boxShadowFirstHomeRecap, radius: RDimension.radiusCard)
        .contentShape(RShape.rect(RDimension.radiusCard))
        // a tap anywhere on the card opens You; VoiceOver's button is the body under the header
        .onTapGesture { openYou?() }
        // change 50 (F231): the lit-blue seal pressed onto the card's corner as it arrives
        .overlay(alignment: .topTrailing) { FirstDaySeal(after: FirstDayEntrance.sealWait(entering: entering)) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("firstHome.recap")
    }

    /// F345: the letter keeps the card letter-sized. When it fits it is laid out plainly; longer, it scrolls inside
    /// the card, its top and foot softened where the words run under.
    private var details: some View {
        ViewThatFits(in: .vertical) {
            letter
            ScrollView {
                letter
            }
            .scrollIndicators(.hidden)
            // the foot fades out, so the words run on under it and the card reads as scrollable
            .mask {
                VStack(spacing: RDimension.space0) {
                    RColor.backgroundRaised
                    LinearGradient(colors: [RColor.backgroundRaised, RColor.backgroundRaised.opacity(0)], startPoint: .top, endPoint: .bottom)
                        .frame(height: RDimension.space6)
                }
            }
            .accessibilityIdentifier("firstHome.recap.scroll")
        }
        .frame(maxHeight: FirstDayLetter.maxHeight)
    }

    /// The welcome and what Retro learned: one element, the button to You when the card opens it.
    private var letter: some View {
        VStack(alignment: .leading, spacing: RDimension.space3) {
            FirstDayWelcome(name: name)
                .modifier(FirstDayEntranceLine(index: 1, waiting: waiting))
            // F345: a line that says an earlier one again is never shown
            ForEach(FirstDayLetter.condensed(learned.areas)) { area in
                VStack(alignment: .leading, spacing: RDimension.space2) {
                    Text(area.title)
                        .rText(.recapHeader)
                        .foregroundStyle(RColor.textLabel)
                    ForEach(area.lines, id: \.self) { line in
                        Text(line)
                            .rText(.recapLine)
                            .foregroundStyle(RColor.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .modifier(FirstDayEntranceLine(index: 2, waiting: waiting))
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityRemoveTraits(.isHeader)
        .accessibilityAddTraits(openYou == nil ? [] : .isButton)
        .accessibilityHint(openYou == nil ? "" : "opens you")
        .accessibilityAction {
            openYou?()
        }
    }
}
