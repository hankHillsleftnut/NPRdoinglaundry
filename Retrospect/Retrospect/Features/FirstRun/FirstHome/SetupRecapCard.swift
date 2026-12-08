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
//  W1 / N24 (founder: "It should be a pretty detailed insight or have some access to other insights. It should be
//  like, "Welcome, here's what we know about you.""): three richer cards behind `-DemoWelcome B1|B2|B3`, under the
//  header "here's what we know about you" and the welcome. B1: one insight in two or three sentences, where it came
//  from, and a row counting the rest. B2: one insight and a chip for each thing noticed; a chip swaps the insight
//  in place (a cross-fade; Reduce Motion: at once). B3: up to three insights, a line each, and the row. The card,
//  its seal, its entrance and the tap to You are the same in all of them.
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
    /// W1 / N24 B2: the insight a chip asked for; nil until one is tapped (the card opens on the one that says most).
    @State private var picked: Int?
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
        let copy = self.copy
        return VStack(alignment: .leading, spacing: RDimension.space3) {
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
            details(copy)
            // W1 / N24 B2: the chips are their own buttons, outside the card's one element
            if copy.shape == .flip, copy.insights.count > 1 {
                chips(copy)
            }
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
    private func details(_ copy: WelcomeLook.Copy) -> some View {
        VStack(alignment: .leading, spacing: RDimension.space3) {
            if copy.shape == .line {
                letter(copy)
            } else {
                known(copy)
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

    /// Today, B and C: the welcome with its one line, then the letter when the look keeps it.
    @ViewBuilder
    private func letter(_ copy: WelcomeLook.Copy) -> some View {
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
                    insight(line)
                }
            }
            .modifier(FirstDayEntranceLine(index: 2, waiting: waiting))
        }
    }

    /// W1 / N24: the richer cards. The welcome alone (the insights stand where its line was), then the look's own
    /// lines, each on the entrance's stagger.
    @ViewBuilder
    private func known(_ copy: WelcomeLook.Copy) -> some View {
        Text(FirstDay.welcome(name: name))
            .rText(.inkTitle)
            .foregroundStyle(RColor.textPrimary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityIdentifier("firstHome.welcome")
            .modifier(FirstDayEntranceLine(index: 1, waiting: waiting))
        switch copy.shape {
        case .flip: flip(copy)
        case .digest: digest(copy)
        default: detailed(copy)
        }
        if let row = copy.row {
            // after the insights; B1's one insight has its source line under it, so never sooner than two lines on
            youRow(row, index: Self.firstInsightLine + max(copy.insights.count, 2)) // literal-ok: the insight and its source
        }
    }

    /// The entrance's place of the first line under the welcome (the header is 0, the welcome 1).
    private static let firstInsightLine = 2 // literal-ok: third line of the card

    /// A learned line (the letter's, and an insight's): inky, as tall as it needs, or held to `limit` lines.
    private func insight(_ words: String, limit: Int? = nil) -> some View {
        Text(words)
            .rText(.recapLine)
            .foregroundStyle(RColor.textPrimary)
            .lineLimit(limit)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// W1 / N24 B1: the one insight in two or three sentences, and under it, quietly, where it came from.
    @ViewBuilder
    private func detailed(_ copy: WelcomeLook.Copy) -> some View {
        if let one = copy.insights.first {
            VStack(alignment: .leading, spacing: RDimension.space2) {
                insight(one.said(WelcomeLook.detailSentences))
                    .modifier(FirstDayEntranceLine(index: Self.firstInsightLine, waiting: waiting))
                if let source = copy.source {
                    Text(source)
                        .rText(.recapHeader)
                        .foregroundStyle(RColor.textLabel)
                        .modifier(FirstDayEntranceLine(index: Self.firstInsightLine + 1, waiting: waiting))
                }
            }
        }
    }

    /// W1 / N24 B2: which insight is on the card, the one a chip asked for or the look's first.
    private func shown(_ copy: WelcomeLook.Copy) -> Int {
        min(max(picked ?? copy.lead, 0), max(copy.insights.count - 1, 0))
    }

    /// W1 / N24 B2: the insight in a sentence or two. A chip swaps it in place: the old one fades as the new one
    /// comes (both at the top of the same box, so the words never slide).
    @ViewBuilder
    private func flip(_ copy: WelcomeLook.Copy) -> some View {
        let index = shown(copy)
        if copy.insights.indices.contains(index) {
            ZStack(alignment: .topLeading) {
                insight(copy.insights[index].said(WelcomeLook.flipSentences))
                    .id(index)
                    .transition(.opacity.animation(RMotion.standard(RNumber.motionDurationFast)))
            }
            .modifier(FirstDayEntranceLine(index: Self.firstInsightLine, waiting: waiting))
        }
    }

    /// W1 / N24 B2: a chip for each thing noticed, the shown one lit. One row, which slides sideways only when the
    /// chips do not fit. Each chip's 44pt touch height overhangs the row, so the row sits as close as its 32.
    private func chips(_ copy: WelcomeLook.Copy) -> some View {
        let index = shown(copy)
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: RDimension.space2) {
                ForEach(copy.insights) { one in
                    Button {
                        // Reduce Motion: the swap is instant
                        withAnimation(reduceMotion ? nil : RMotion.standard(RNumber.motionDurationBase)) { picked = one.id }
                    } label: {
                        Text(one.chip)
                            .rText(.pill)
                            .lineLimit(1)
                    }
                    .rButtonStyle(WelcomeChipStyle(lit: one.id == index))
                    .accessibilityAddTraits(one.id == index ? .isSelected : [])
                    .accessibilityHint("shows this on the card")
                    .accessibilityIdentifier("firstHome.recap.chip")
                }
            }
        }
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        .padding(.vertical, -(RDimension.sizeTouchTarget - RDimension.sizeControlSmall) / 2)
        .modifier(FirstDayEntranceLine(index: Self.firstInsightLine + 1, waiting: waiting))
    }

    /// W1 / N24 B3: up to three insights, a line each (two lines at most), each under its area in the label style.
    /// An area that holds the line above too is named once.
    private func digest(_ copy: WelcomeLook.Copy) -> some View {
        ForEach(Array(copy.insights.enumerated()), id: \.element.id) { index, one in
            VStack(alignment: .leading, spacing: RDimension.space1) {
                if index == 0 || copy.insights[index - 1].area != one.area {
                    Text(one.area)
                        .rText(.recapHeader)
                        .foregroundStyle(RColor.textLabel)
                }
                insight(one.said(WelcomeLook.digestSentences), limit: WelcomeLook.longLineLimit)
            }
            .modifier(FirstDayEntranceLine(index: Self.firstInsightLine + index, waiting: waiting))
        }
    }

    /// W1 / N24 B1, B3: the last row, the count of what else was noticed and a chevron. It is part of the card's one
    /// element, and the card's own tap opens You.
    private func youRow(_ words: String, index: Int) -> some View {
        HStack(spacing: RDimension.space1) {
            Text(words)
                .rText(.recapHeader)
                .foregroundStyle(RColor.textSecondary)
            YouChevron()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityIdentifier("firstHome.recap.more")
        .modifier(FirstDayEntranceLine(index: index, waiting: waiting))
    }
}

/// W1 / N24 B2: a chip on the welcome card. 32 tall, a true pill, in a 44pt touch height. Lit: the accent wash,
/// accent words and an accent edge, so the shown one is told apart without colour. At rest: a sunken wash.
private struct WelcomeChipStyle: ButtonStyle {
    let lit: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed
        return configuration.label
            .foregroundStyle(lit ? RColor.accentText : RColor.textSecondary)
            .padding(.horizontal, RDimension.space3)
            .frame(minHeight: RDimension.sizeControlSmall)
            .background(lit ? RColor.accentSubtle : RColor.backgroundSunken, in: RShape.pill)
            .overlay {
                RShape.pill
                    .strokeBorder(RColor.accentBorder, lineWidth: RDimension.sizeBorderDefault)
                    .opacity(lit ? 1 : 0)
            }
            .scaleEffect(pressed && !reduceMotion ? RNumber.motionScalePressSmall : 1)
            .animation(RMotion.standard(pressed ? RNumber.motionDurationPressIn : RNumber.motionDurationPressOut), value: pressed)
            .frame(minHeight: RDimension.sizeTouchTarget)
            .contentShape(Rectangle())
    }
}
