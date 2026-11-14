//
//  AnswerCard.swift
//  V2.you · YO-2's parts: what was found (Paper c:answer/found 1G9Y-0, c:answer/abstained K24-0), its
//  numbered sources (c:source-result/rest 1G9P-0) and "only what's certain" (1G91-0).
//  - The card: background.raised on the raised depth stack, radius.card, padding 20, 8 between lines:
//    "what i found" (Geist 12 medium, text.label), the answer in the inky face at text-xl, then the guess
//    or the closest thing in SF 17, text.secondary. Small raised numbers cite the sources, set after the
//    full stop (`AnswerText`, change 21). They are words, not links: a mark is 3 to 7pt wide, far
//    under a 44pt target, so the numbered source rows below (56 high) are the one way in (QA batch 5;
//    YO-D21). VoiceOver reads the card as one sentence with each citation as "source n".
//  - Sources: "sources" over one grouped panel of `YouSourceRow`s (name over kind and date). A row opens its source's
//    page only when one is drawn (the journal entry, YO-3); the others are drawn the same but inert (YO-D7).
//  - "only what's certain": a wash panel (radius.panel, min 56, padding 8 / 16) with a switch; on, the
//    guess line and the source that only backs it fold away.
//
import SwiftUI

struct AnswerCard: View {
    let answer: Flows.Answer
    /// The second line as the page shows it now (nil when hidden by "only what's certain").
    let secondLine: [Flows.Cited]?

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(alignment: .leading, spacing: RDimension.space2) {
            Text("what i found")
                .rText(.labelMedium)
                .foregroundStyle(RColor.textLabel)
            Text(AnswerText.attributed(answer.headline, readingSize: RTextStyle.inkEntry.scaledSize(at: dynamicTypeSize)))
                .rText(.inkEntry)
                .foregroundStyle(RColor.textPrimary)
                .rBalancedLines()
            if let secondLine {
                Text(AnswerText.attributed(secondLine, readingSize: RTextStyle.body.scaledSize(at: dynamicTypeSize)))
                    .rText(.body)
                    .foregroundStyle(RColor.textSecondary)
                    .rBalancedLines()
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(RDimension.space5)
        .rRaised(RDimension.radiusCard)
        // one element: the citations read as "source 1" (a superscript "¹" would read as a bare digit)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.spoken(answer.headline, secondLine))
    }

    /// What VoiceOver reads for the card: "what i found. after days you run, (source 1) and when …".
    static func spoken(_ headline: [Flows.Cited], _ secondLine: [Flows.Cited]?) -> String {
        (["what i found.", AnswerText.spoken(headline)] + (secondLine.map { [AnswerText.spoken($0)] } ?? [])).joined(separator: " ")
    }
}

/// "sources" and the rows (1G97-0): the label 8 above one grouped panel. While a question is out the
/// label is "sources so far" and the rows are the ones found so far, with their kind's glyph (change
/// 17); the page swaps this list for the answer's as a whole when the answer lands.
struct SourceList: View {
    var label = "sources"
    let sources: [Flows.SourceResult]
    let open: (Flows.SourceOpen) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: RDimension.space1) {
            RSectionLabel(title: label)
            REvidenceGroup {
                ForEach(sources) { source in
                    // Paper draws › on every source; one with no page yet is drawn the same, inert (YO-D7)
                    YouSourceRow(source: source, action: source.open.map { destination in { open(destination) } })
                        // "only what's certain" folds a row away: a 140 fade, on the page's own clock
                        .transition(.opacity.animation(RMotion.standard(RNumber.motionDurationFast)))
                }
            }
        }
    }
}

/// "only what's certain · hides the 1 guess" with its switch (1G91-0). A tap anywhere on the wash row
/// toggles it (as the switch does); VoiceOver reads it once, as the switch, with the subline as its hint.
struct OnlyCertainRow: View {
    @Binding var isOn: Bool

    var body: some View {
        HStack(spacing: RDimension.space3) {
            VStack(alignment: .leading, spacing: RDimension.sizeBorderRing) {
                Text("only what's certain")
                    .rText(.textMdMedium)
                    .foregroundStyle(RColor.textPrimary)
                Text(YouModel.onlyCertainSubline)
                    .rText(.metaLine)
                    .foregroundStyle(RColor.textLabel)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture { isOn.toggle() }
            .accessibilityHidden(true)
            RSwitch(label: "only what's certain", isOn: $isOn)
                .accessibilityHint(YouModel.onlyCertainSubline)
        }
        .padding(.vertical, RDimension.space2)
        .padding(.horizontal, RDimension.space4)
        .frame(maxWidth: .infinity, minHeight: RDimension.sizeRowDefault)
        // the rest of the row toggles from a layer under the switch: a tap on the switch is the switch's
        // alone, so one tap is one flip, never two
        .background {
            RShape.rect(RDimension.radiusPanel)
                .fill(RColor.surfaceWash)
                .onTapGesture { isOn.toggle() }
        }
    }
}
