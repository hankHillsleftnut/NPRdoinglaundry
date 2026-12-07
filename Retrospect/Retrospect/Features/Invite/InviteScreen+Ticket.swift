//
//  InviteScreen+Ticket.swift
//  Change 41 (F187, F201): where the ticket sits (one place in every phase, founder 7 Dec). Kept out of the
//  screen's body so it can be tested on its own.
//
import SwiftUI

extension InviteScreen {
    /// Founder 7 Dec (decided: "ticket position must not shift between phases"): one place for the ticket in every
    /// phase, Paper's 104 from the screen's top (clear of the keyboard while typing). Before, a printed ticket
    /// sat centred over its words and rose once torn, so the whole page moved between states.
    static func ticketTopPadding(compact: Bool, safeTop: CGFloat) -> CGFloat {
        compact ? RDimension.space8 : max(ticketTop - safeTop, RDimension.space8)
    }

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
