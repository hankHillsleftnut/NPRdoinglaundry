//
//  SourceTextView.swift
//  V2.you · a source's text on its page (change 23, F103; Paper "5 · You and search", frame 3): headings
//  and text in the reading face, on the page itself (no card). Type from the tokens only:
//  - a paragraph is `bodyReading` (SF 17, leading 1.45), text.primary;
//  - a heading is the same size in medium (`bodyMedium`), with more room above it than below, so it
//    belongs to what follows; a deep heading (4 to 6) is `textMdMedium`, text.secondary;
//  - a list row hangs its mark (•, "2.", a box) in a fixed lane, text.label, the words aligned beside it;
//  - a quote stands behind a border.strong bar, text.secondary; code is mono on surface.wash.
//  The blocks are lazy, so a long document builds only what is on screen and scrolls like any page.
//  VoiceOver reads each block as one element; headings are headings.
//
import SwiftUI

struct SourceTextView: View {
    let blocks: [SourceText.Block]

    var body: some View {
        LazyVStack(alignment: .leading, spacing: RDimension.space3) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { index, block in
                SourceTextBlock(block: block, first: index == 0)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct SourceTextBlock: View {
    let block: SourceText.Block
    let first: Bool

    @ScaledMetric(relativeTo: .body) private var markLane = RDimension.space6
    @ScaledMetric(relativeTo: .body) private var boxSize = RDimension.sizeIconSmall

    var body: some View {
        switch block {
        case let .heading(level, text):
            Text(text)
                .rText(level <= Self.deepHeading ? .bodyMedium : .textMdMedium)
                .foregroundStyle(level <= Self.deepHeading ? RColor.textPrimary : RColor.textSecondary)
                // a heading sits nearer what it heads than what came before
                .padding(.top, first ? RDimension.space0 : RDimension.space3)
                .accessibilityAddTraits(.isHeader)
        case let .paragraph(text):
            Text(text)
                .rText(.bodyReading)
                .foregroundStyle(RColor.textPrimary)
        case let .item(marker, depth, text):
            HStack(alignment: .firstTextBaseline, spacing: RDimension.space0) {
                mark(marker)
                    .frame(width: markLane, alignment: .leading)
                    .accessibilityHidden(true)
                Text(text)
                    .rText(.bodyReading)
                    .foregroundStyle(RColor.textPrimary)
            }
            .padding(.leading, markLane * CGFloat(depth))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Self.spoken(marker, block.plain))
        case let .quote(text):
            Text(text)
                .rText(.bodyReading)
                .foregroundStyle(RColor.textSecondary)
                .padding(.leading, RDimension.space4)
                .overlay(alignment: .leading) {
                    RColor.borderStrong.frame(width: RDimension.sizeBorderRing)
                        .accessibilityHidden(true)
                }
        case let .code(text):
            Text(text)
                .rText(.voiceLength)
                .foregroundStyle(RColor.textPrimary)
                .padding(RDimension.space3)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RColor.surfaceWash, in: RShape.rect(RDimension.radiusDefault))
        case .rule:
            RHairline()
                .padding(.vertical, RDimension.space2)
        }
    }

    /// Headings 1 to 3 are full size; 4 to 6 are the small medium.
    private static let deepHeading = 3

    @ViewBuilder
    private func mark(_ marker: SourceText.Marker) -> some View {
        switch marker {
        case .bullet:
            Text("•")
                .rText(.bodyReading)
                .foregroundStyle(RColor.textLabel)
        case let .number(number):
            Text(number)
                .rText(.bodyReading)
                .monospacedDigit()
                .foregroundStyle(RColor.textLabel)
        case let .box(done):
            RSymbol(name: done ? "checkmark.square" : "square", size: .small, tint: done ? RColor.iconDefault : RColor.iconMuted)
                .frame(width: boxSize, height: boxSize)
        }
    }

    /// "done: books", "not done: kettle"; a bullet or a number reads as its words.
    static func spoken(_ marker: SourceText.Marker, _ words: String) -> String {
        switch marker {
        case .bullet: words
        case let .number(number): "\(number) \(words)"
        case let .box(done): "\(done ? "done" : "not done"): \(words)"
        }
    }
}
