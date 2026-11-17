//
//  InviteScreen+Ticket.swift
//  Change 41 (F187, F201): where the ticket sits, and how the words under it hand over. Kept out of the
//  screen's body so each can be tested on its own.
//
import SwiftUI

extension InviteScreen {
    /// A printed ticket waiting to be torn sits in the middle of the page (with its caption and the hint under
    /// it); once torn it rises to the top for "you're in". While typing it keeps Paper's 104 from the top, so the
    /// keyboard never covers the stub. `spare` is the page's height less the ticket's.
    static func ticketTopPadding(
        phase: InviteModel.Phase, fallen: Bool, compact: Bool, safeTop: CGFloat, spare: CGFloat
    ) -> CGFloat {
        let top = compact ? RDimension.space8 : max(ticketTop - safeTop, RDimension.space8)
        switch phase {
        case .printing, .ready, .sealing:
            let words = RDimension.space6 + RDimension.space16 + RDimension.space5 // the caption and the hint under the ticket
            return max(top, (spare - words) / 2)
        default:
            return fallen ? RDimension.space8 : top
        }
    }

    /// The outgoing words leave quickly; the incoming ones wait until they have gone (never printed over each other).
    static let handOver = AnyTransition.asymmetric(
        insertion: AnyTransition(.blurReplace).animation(RMotion.standard(RNumber.motionDurationSlow).delay(RNumber.motionDurationFast)),
        removal: AnyTransition.opacity.animation(RMotion.exit(RNumber.motionDurationFast))
    )

    /// The line under the slot, on the leading margin (F363).
    var promiseLineView: some View {
        // F364: the mark sits level with the first line's capitals, wrapped or not
        HStack(alignment: .firstTextBaseline, spacing: RDimension.space2) {
            if model.phase == .signingIn {
                RSpinner(diameter: RDimension.sizeIconDefault)
                    .rOnFirstLine(of: .body)
            } else if model.phase == .waiting(.offline) {
                RSymbol(name: "wifi.slash", size: .small, tint: RColor.textLabel)
                    .rOnFirstLine(of: .body)
            }
            Text(model.promiseLine)
                .rText(.body)
                .foregroundStyle(model.phase == .waiting(.offline) ? RColor.textLabel : RColor.textSecondary)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .id(model.promiseLine)
        .rBlurReplace()
    }
}
