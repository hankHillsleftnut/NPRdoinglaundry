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
//  first home is seen after the paywall, the card rises into place and settles (from a step below, faint and a
//  little small, on the settling spring), its lines following one after another, and then the seal is stamped
//  onto its corner with its haptic. Once: never again on a tab change or a later launch (`FirstDayEntrance`).
//  Reduce Motion: the card fades in where it rests and the seal is just there.
//  F345, F348: what Retro learned is a short letter (`FirstDayLetter`): repeats are dropped and it is about two
//  paragraphs. The card never scrolls inside: it is as tall as its letter and the journal page scrolls.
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

    /// The card before it arrives: a step below its place, faint, a little small; with Reduce Motion only faint.
    /// No blur: a blur over the whole card would be recomputed on every frame of the rise (F353, 120 fps).
    static func pose(waiting: Bool, reduceMotion: Bool) -> RRisePose {
        guard waiting else { return .rest }
        var below = RRisePose.below
        below.blur = 0
        return reduceMotion ? below.withoutMotion : below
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
            .animation(FirstDayEntrance.line(index, reduceMotion: reduceMotion), value: waiting)
    }
}

struct SetupRecapCard: View {
    let name: String?
    let learned: FirstDayLearned
    var openYou: (() -> Void)?
    /// F331: this showing plays the entrance (decided once, when the card is made).
    private let entering: Bool
    private let header: String
    private let line: String
    /// W1: how much the card says (`-DemoWelcome`; today's words unless a launch asks for B or C).
    private let look: WelcomeLook
    @State private var waiting: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// `arrives`: the hand-off from the first run in this launch (the host's `celebrate`).
    /// F658: the same card welcomes the person on any day their journal is empty, with its own header and line.
    init(
        name: String?, learned: FirstDayLearned, openYou: (() -> Void)? = nil, arrives: Bool = false,
        header: String = FirstDay.recapTitle, line: String = FirstDay.welcomeLine, look: WelcomeLook = .current
    ) {
        self.look = look
        self.header = header
        self.line = line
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

    /// W1: the card's words in the chosen look (today: the header, the line and the letter, as passed in).
    private var copy: WelcomeLook.Copy {
        look.copy(header: header, line: line, areas: learned.areas)
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: RDimension.space3) {
            // its own header element, so VoiceOver's headings rotor finds the card (A3)
            // W1 B, C: no header; the card is the welcome and one line
            if let header = copy.header {
                Text(header)
                    .rText(.recapHeader)
                    .foregroundStyle(RColor.textLabel)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityAddTraits(.isHeader)
                    .modifier(FirstDayEntranceLine(index: 0, waiting: waiting))
            }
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

    /// The welcome and what Retro learned: one element, the button to You when the card opens it. F348: never a
    /// scroll inside the card; it is as tall as its letter (about two paragraphs, `FirstDayLetter`).
    private var details: some View {
        VStack(alignment: .leading, spacing: RDimension.space3) {
            FirstDayWelcome(name: name, line: copy.line, lineLimit: copy.lineLimit)
                .modifier(FirstDayEntranceLine(index: 1, waiting: waiting))
            // F345: a line that says an earlier one again is never shown
            // W1 B, C: the letter is not on the card; it is one tap away on You
            ForEach(copy.letter ? FirstDayLetter.condensed(learned.areas) : []) { area in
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
        // W1 B, C: with no header above it, the welcome stays the card's heading for the rotor
        .accessibilityRemoveTraits(copy.header == nil ? [] : .isHeader)
        .accessibilityAddTraits(openYou == nil ? [] : .isButton)
        .accessibilityHint(openYou == nil ? "" : "opens you")
        .accessibilityAction {
            openYou?()
        }
    }
}
