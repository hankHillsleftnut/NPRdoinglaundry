//
//  InvitePasteOffer.swift
//  #39 (F255): the invite link page copies the link; on first launch the gate offers the system Paste
//  button, one tap and no "Allow Paste" prompt. Whether to offer it is asked of the pasteboard's patterns
//  only (`detectPatterns`: metadata, never the text, never a prompt). The text is read only by the system
//  control, when the person taps it.
//
import SwiftUI
import UIKit

struct InvitePasteOffer: View {
    let model: InviteModel
    @State private var offered = false
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        // a VStack, not a Group: with nothing offered it is still there (zero tall) to watch the pasteboard
        VStack(spacing: RDimension.space0) {
            if offered, model.phase == .typed, !model.codeLocked {
                HStack(spacing: RDimension.space3) {
                    Text(InviteModel.pasteLead)
                        .rText(.body)
                        .foregroundStyle(RColor.textSecondary)
                    PasteButton(payloadType: String.self) { texts in
                        Task { @MainActor in
                            if model.paste(texts) {
                                offered = false
                            }
                        }
                    }
                    .labelStyle(.titleAndIcon)
                    .buttonBorderShape(.capsule)
                    .accessibilityLabel(InviteModel.pasteSpoken)
                    .accessibilityIdentifier("invite.paste")
                }
                .padding(.top, RDimension.space6)
                .transition(.blurReplace)
            }
        }
        .animation(RMotion.standard(RNumber.motionDurationBase), value: offered)
        .task { await detect() }
        .onChange(of: scenePhase) { _, now in
            if now == .active {
                Task { await detect() }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIPasteboard.changedNotification)) { _ in
            Task { await detect() }
        }
    }

    /// A link, or a short word that could be a code, is on the pasteboard: patterns only, no prompt.
    private func detect() async {
        let board = UIPasteboard.general
        guard board.hasStrings else {
            offered = false
            return
        }
        let patterns = await (try? board.detectedPatterns(for: [\.probableWebURL, \.probableWebSearch])) ?? []
        offered = !patterns.isEmpty
    }
}
