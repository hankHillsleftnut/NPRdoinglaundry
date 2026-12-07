//
//  InviteScreen+Ticket.swift
//  Change 41 (F187, F201): where the ticket sits (founder 7 Dec: in the middle while it's torn, then up). Kept out
//  of the screen's body so it can be tested on its own.
//
import SwiftUI

extension InviteScreen {
    /// Founder 7 Dec, round two ("the ticket should be in the middle as it's swiped on. And then it should move up"):
    /// a printed ticket waiting to be torn sits in the middle of the page (nothing is written under it, so the middle
    /// is the ticket's own); once torn it springs up to Paper's 104, where "you're in" comes under it. Typing (and a
    /// refused code, which keeps the keyboard's place) stays at 104 so the keyboard never covers the stub.
    /// `page` is the page's height inside the safe area; `ticket` the ticket's.
    static func ticketTopPadding(
        phase: InviteModel.Phase, compact: Bool, safeTop: CGFloat, page: CGFloat, ticket: CGFloat
    ) -> CGFloat {
        let top = compact ? RDimension.space8 : max(ticketTop - safeTop, RDimension.space8)
        return centres(phase) ? max(top, (page - ticket) / 2) : top
    }

    /// The phases in which the ticket waits in the middle: printed, and being torn.
    static func centres(_ phase: InviteModel.Phase) -> Bool {
        phase == .printing || phase == .ready || phase == .sealing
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
