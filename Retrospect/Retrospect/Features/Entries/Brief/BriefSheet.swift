//
//  BriefSheet.swift
//  V2.journal J3, JR-2 today's brief (Paper 1FMG-0 playing, GLN-0 paused, GNY-0 played, GQ9-0 quiet).
//  The player sheet's parts, reused as they are (PS.sheet.a): the header (the 22 mark, the brief's
//  headline, share and collapse), "correct this part" (cosmetic, founder Q1 = C), RScrubber counting
//  the parts ("1 of 3 · the article") and RTransport with its "…" menu (inert rows, Q2 = B) and 1.0×.
//  Where ON-11 shows the transcript, JR-2 shows the brief the same way (F312): its parts as plain reading
//  text, the part being read bright and the others faint, with no card around any of it; a quiet day, one
//  inky line centred in the open space and no "correct this part" (Paper draws none there).
//  Hidden (scope §0): the source line's chevron (no destination drawn) and the mini-player after the
//  collapse (not drawn): the collapse goes back to the journal.
//
import SwiftUI

struct BriefSheet: View {
    let model: BriefSheetModel

    var body: some View {
        VStack(spacing: RDimension.space0) {
            PlayerSheetHeader(title: model.title, shareText: model.shareText, onCollapse: model.collapse)
                .padding(.top, RDimension.space1)
            middle
                .frame(maxHeight: .infinity, alignment: .top)
            if !model.isQuiet {
                CorrectThisPart()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, RDimension.space4)
            }
            if model.canControlPlayback {
                RScrubber(playback: model.playback, partLabel: .counted)
                    .padding(.top, model.isQuiet ? RDimension.space8 : RDimension.space5)
                RTransport(playback: model.playback, more: moreRows)
                    .padding(.top, RDimension.space6)
            }
        }
        .accessibilityAction(.escape) { model.collapse() }
    }

    /// Text-only briefs keep their words independently of the one player.
    @ViewBuilder
    private var middle: some View {
        if model.showsWords {
            brief
        } else {
            Color.clear
        }
    }

    @ViewBuilder
    private var brief: some View {
        switch model.content.kind {
        case let .quiet(line, note):
            BriefQuietLine(line: line, note: note)
                .padding(.bottom, RDimension.space16)
                .frame(maxHeight: .infinity)
        case .brief:
            // F312: the brief reads as plain text, like the episode's words; no card, no "playing now" header
            BriefReading(parts: model.parts, current: model.readingIndex)
        }
    }

    /// The brief's own artwork, as its mini-player wears it (`MiniPlayerContent`): what blooms behind the header.
    static let artwork = RArtworkRecipes.morning

    /// The "…" rows, as the player sheet draws them (founder Q2 = B): choosing one only closes the menu.
    private var moreRows: [RMenuRow] {
        PlayerSheetModel.MoreItem.allCases.map { item in
            RMenuRow(
                id: item.rawValue,
                title: item.title,
                symbol: item.symbol,
                opensMore: item.opensMore,
                accessibilityNote: PlayerSheetModel.notAvailableYet
            ) {}
        }
    }
}

extension View {
    /// F313: the brief as the full-screen player (the `.player` detent): its content sits a little below the
    /// card's top edge, as the episode's does, and its artwork's colours bloom behind the header.
    func briefPlayerPage() -> some View {
        playerPageTop()
            .rPlayerBloom(BriefSheet.artwork)
    }
}
