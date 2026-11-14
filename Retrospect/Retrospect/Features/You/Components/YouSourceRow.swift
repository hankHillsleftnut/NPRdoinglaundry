//
//  YouSourceRow.swift
//  V2.you · one source under an answer (change 22, F102; Paper "5 · You and search", frames 1 and 2):
//  its name over what kind of thing it is and when ("Tenancy agreement" over "doc · mar 2025").
//  The evidence row's shape (min 56, padding 12 / 16, 12 between parts, a 32 well, ›), with the two
//  lines the other way up: here the name is what you look for, so it leads in SF 14 text.primary and the
//  kind line sits under it in Geist 12 text.label. The well holds the kind's glyph while the source is
//  only found (change 17), then the number the answer cites it by, in the accent's text colour: the same
//  ink as the small figures in the answer, so the eye ties them together.
//  Rows sit in one grouped panel (REvidenceGroup). A row with nowhere to open is the same row, inert.
//
import SwiftUI

struct YouSourceRow: View {
    let source: Flows.SourceResult
    /// Opens the source. Nil: nowhere to open yet (drawn the same, inert: YO-D7).
    var action: (() -> Void)?

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if let action {
            Button(action: action) { row }
                .rPress(kind: .wash())
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Self.spoken(source))
                .accessibilityAddTraits(.isButton)
        } else {
            row
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Self.spoken(source))
                .youInert()
        }
    }

    /// "source 1, Tenancy agreement, doc, mar 2025"; a source the answer doesn't cite has no number to say.
    static func spoken(_ source: Flows.SourceResult) -> String {
        let lead = source.number.map { "source \($0), " } ?? ""
        return "\(lead)\(source.title), \(source.meta.replacingOccurrences(of: " · ", with: ", "))"
    }

    /// The 32 well: the kind's glyph while the source is only found, the number once the answer rests
    /// on it. The change happens in place (Settle In Place), so the row is the same object throughout.
    private var well: some View {
        ZStack {
            if let number = source.number {
                // a figure that counts, so mono (screen rules 4); accent.text, as the figures in the answer
                Text(String(number))
                    .rText(.voiceLength)
                    .foregroundStyle(RColor.accentText)
                    .transition(.rBlurReplace(reduceMotion: reduceMotion))
            } else {
                RSymbol(
                    name: source.symbol,
                    tint: RColor.iconMuted,
                    glyphScale: RSymbol.defaultGlyphScale * RDimension.sizeIconInWell / RDimension.sizeIconDefault
                )
                .transition(.rBlurReplace(reduceMotion: reduceMotion))
            }
        }
        .frame(width: RDimension.sizeSourceIcon, height: RDimension.sizeSourceIcon)
        .background(RColor.surfaceWash, in: RShape.rect(RDimension.radiusDefault))
    }

    private var row: some View {
        HStack(spacing: RDimension.space3) {
            well
            VStack(alignment: .leading, spacing: RDimension.sizeBorderRing) {
                Text(source.title)
                    .rText(.evidenceWords)
                    .foregroundStyle(RColor.textPrimary)
                    // one line, ellipsis; at accessibility sizes two, never clipped mid-glyph
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
                    .truncationMode(.tail)
                Text(source.meta)
                    .rText(.metaLine)
                    .foregroundStyle(RColor.textLabel)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .multilineTextAlignment(.leading)
            YouChevron()
        }
        .padding(.vertical, RDimension.space3)
        .padding(.horizontal, RDimension.space4)
        .frame(maxWidth: .infinity, minHeight: RDimension.sizeRowDefault)
        .contentShape(Rectangle())
    }
}
