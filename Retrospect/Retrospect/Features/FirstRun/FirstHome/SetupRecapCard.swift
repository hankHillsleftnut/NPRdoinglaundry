//
//  SetupRecapCard.swift
//  FH.home: the first home card, "here's what we learned about you" (founder, 5 Nov; Paper ON-13 1FJ6-0's
//  shell). A raised card (background.raised, radius.card; top light, 0.5 hairline, contact 0 1 2, cast
//  0 10 24 −12), padded spacing-5 with spacing-3 between: the header (Geist text-sm medium, text.label), the
//  welcome ("welcome, sam.", inky title) with its one sentence, then everything Retro has learned, area by
//  area, once it is read (nothing is invented, and nothing before it loads). Tapping it opens the You tab.
//  VoiceOver: the header is its own heading; the welcome and the learned lines are one element under it,
//  a button to You when the card opens it.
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

struct SetupRecapCard: View {
    let name: String?
    let learned: FirstDayLearned
    var openYou: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: RDimension.space3) {
            // its own header element, so VoiceOver's headings rotor finds the card (A3)
            Text(FirstDay.recapTitle)
                .rText(.recapHeader)
                .foregroundStyle(RColor.textLabel)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityAddTraits(.isHeader)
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
        .overlay(alignment: .topTrailing) { FirstDaySeal() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("firstHome.recap")
    }

    /// The welcome and what Retro learned: one element, the button to You when the card opens it.
    private var details: some View {
        VStack(alignment: .leading, spacing: RDimension.space3) {
            FirstDayWelcome(name: name)
            ForEach(learned.areas) { area in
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
