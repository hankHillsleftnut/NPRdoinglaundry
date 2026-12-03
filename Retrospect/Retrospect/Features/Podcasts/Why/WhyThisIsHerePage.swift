//
//  WhyThisIsHerePage.swift
//  V2.podcasts.b · PC-3 why this is here, inside the player sheet (Paper 1FXR-0): the header (a 32
//  wash back chevron, the episode's title, the 34 collapse; 1FZA-0), then one scroll 24 under it with
//  32 between groups (1FY0-0): the claim (RClaim, stated or asked), "what it rests on" over the
//  evidence rows in one panel (REvidenceRow in REvidenceGroup), and the moment in the episode where
//  Retro says it (EpisodeMomentCard). "not right" sits under the scroll, 16 above it (1FXT-0).
//  The card's shadow is never clipped by the scroll (comment c-vkm9o5 → `.scrollClipDisabled()`).
//  Not drawn (founder-review lean): "and n more" under the rows, and "nothing to show yet" when no
//  source can be shown.
//  Controls Paper draws with nothing behind them yet (the rows' ›, "not right": SCREEN-MAP row 80,
//  G6; back and "hear it" until the player hosts the page) are drawn as Paper draws them and inert,
//  with the VoiceOver value "not available yet" (consistency rules, DECISIONS.md 27 Oct).
//
import SwiftUI

struct WhyThisIsHerePage: View {
    let model: WhyThisIsHereModel

    var body: some View {
        VStack(spacing: RDimension.space0) {
            header
                .padding(.top, RDimension.space1)
                // back's and close's 44 hit frames hang 5 below the 34 row, over the scroll view: the header stays on
                // top so the whole of each target takes taps
                .zIndex(1)
            ScrollView {
                columnContent
                    .padding(.top, RDimension.space6)
                    .padding(.bottom, RDimension.space4)
            }
            // the cards' shadows may spill sideways past the column (c-vkm9o5), but the column never
            // draws over the header or under "not right" while it scrolls
            .scrollClipDisabled()
            .mask { Rectangle().padding(.horizontal, -RDimension.layoutSheetInset) }
            .scrollIndicators(.hidden)
            // F244: the sheet's own soft edges, on its surface
            .rInsetEdges()
            .frame(maxHeight: .infinity)
            // the correction flow isn't drawn yet (G6): drawn as Paper draws it, inert
            WhyInertPill(title: "not right", symbol: "text.bubble", size: .medium)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, RDimension.space4)
                .accessibilityIdentifier("why.notRight")
        }
        // VoiceOver's escape goes back to the player when it hosts the page, else closes the sheet
        .accessibilityAction(.escape) { (model.back ?? model.dismiss)() }
        .accessibilityIdentifier("why")
    }

    /// The claim, what it rests on, and the moment (Paper 1FY0-0: 32 between groups).
    private var columnContent: some View {
        VStack(alignment: .leading, spacing: RDimension.space8) {
            RClaim(kind: model.content.kind, text: model.content.claim, meta: model.content.meta)
            restsOn
            if let moment = model.content.moment {
                // Paper 1FY1-0: 8 from the label to the card; RSectionLabel brings 4
                VStack(alignment: .leading, spacing: RDimension.space1) {
                    RSectionLabel(title: model.content.momentLabel)
                    EpisodeMomentCard(moment: moment, hearIt: hearIt)
                }
            }
        }
    }

    /// "hear it" plays only once the player hosts the page.
    private var hearIt: (() -> Void)? {
        guard model.hearIt != nil else { return nil }
        return { model.playMoment() }
    }

    /// Paper's back (1FZI-0): a button when the player hosts the page, else drawn and inert.
    @ViewBuilder private var back: some View {
        if let back = model.back {
            Button(action: back) { WhyBackFace() }
                .rPress(small: true)
                .accessibilityLabel("back to the player")
        } else {
            WhyBackFace()
                .accessibilityElement()
                .accessibilityLabel("back to the player")
                .accessibilityValue(WhyThisIsHereModel.notAvailableYet)
        }
    }

    /// Paper 1FZA-0: back and the title 8 apart on the left, collapse on the right.
    private var header: some View {
        HStack(spacing: RDimension.space2) {
            back
                // F563: the 32 circle on the sheet's leading line, as the player's mark is
                .rSheetHeaderCircle(.leading, overhang: RIconButton.Role.overhang(visible: RDimension.sizeControlSmall))
                .accessibilityIdentifier("why.back")
            Text(model.content.episodeTitle)
                .rText(.playerHeaderTitle)
                .foregroundStyle(RColor.textPrimary)
                .lineLimit(1)
                .truncationMode(.tail)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: RDimension.space2)
            RIconButton(symbol: "chevron.down", label: "close", role: .sheetHeader, action: model.dismiss)
                .rSheetHeaderCircle(.trailing) // F563: on the 28 inset in a 34 row, as the player's collapse
                .accessibilityHint("closes the player")
                .accessibilityIdentifier("why.close")
        }
        .frame(minHeight: RDimension.sizePlayerHeaderButton)
    }

    /// "what it rests on" and the rows. With no row to show, the section is undrawn: debug builds
    /// show the founder-review lean ("nothing to show yet"), the shipped page leaves it out; "and n
    /// more" under the rows is debug-only too (founder 27 Oct: state screens live in the sandbox).
    private var restsOn: some View {
        // Paper 1FYC-0: 8 from the label to the panel; RSectionLabel brings 4
        VStack(alignment: .leading, spacing: RDimension.space1) {
            if !model.content.evidence.isEmpty {
                RSectionLabel(title: "what it rests on")
                REvidenceGroup {
                    ForEach(model.content.evidence) { row in
                        REvidenceRow(leading: .kind(symbol: row.kind.symbol), meta: row.meta, words: row.words) {}
                            // drawn with Paper's ›, inert until a source opens (row 80): no press, no dimming
                            .disabled(true)
                            .accessibilityValue(WhyThisIsHereModel.notAvailableYet)
                    }
                }
            }
            #if DEBUG
            WhyUndrawnLines(evidenceShown: !model.content.evidence.isEmpty, more: model.content.more)
            #endif
        }
    }
}
