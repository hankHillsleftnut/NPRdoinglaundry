//
//  InviteFootRow.swift
//  Founder 7 Dec (decided, layout C, "the ticket says it"): nothing is written under the ticket. Anything
//  auxiliary sits on one quiet centred line at the foot of the page, "paste link · waitlist · sign in", each
//  shown only when it can work. Replaces the stacked links under the ticket and the floating system Paste
//  capsule (#39, F255).
//
//  Paste: whether to offer it is still asked of the pasteboard's patterns only (`detectPatterns`: metadata,
//  never the text, never a prompt). Reading the text now happens on our own tap rather than the system
//  PasteButton's, so iOS shows its "Allow Paste" prompt the first time (the person can allow it always in
//  Settings). The PR notes this.
//
import SwiftUI
import UIKit

struct InviteFootRow: View {
    let model: InviteModel
    @State private var pasteOffered = false
    @Environment(\.scenePhase) private var scenePhase

    private struct Item: Identifiable {
        let id: String
        let words: String
        let spoken: String
        let action: () -> Void
    }

    private var items: [Item] {
        var items: [Item] = []
        if pasteOffered, model.phase == .typed, !model.codeLocked {
            items.append(Item(id: "invite.paste", words: InviteModel.footPaste, spoken: InviteModel.footPasteSpoken) { paste() })
        }
        if model.offersWaitlist {
            items.append(Item(id: "invite.waitlist", words: InviteModel.footWaitlist, spoken: InviteModel.waitlistAction) {
                model.openWaitlist()
            })
        }
        // second review, finding 9: one way to sign in at a time; "sign in to check it" wins while it shows
        if model.offersCheckBySignIn {
            items.append(Item(id: "invite.checkBySignIn", words: InviteModel.footSignIn, spoken: InviteModel.checkBySignInAction) {
                Task { await model.checkBySignIn() }
            })
        } else if model.offersMemberSignIn {
            items.append(Item(id: "invite.member", words: InviteModel.footSignIn, spoken: InviteModel.memberAction) {
                model.memberSignIn()
            })
        }
        return items
    }

    var body: some View {
        let items = items
        HStack(spacing: RDimension.space0) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                if index > 0 {
                    Text("·")
                        .rText(.metaLine)
                        .foregroundStyle(RColor.textTertiary)
                        .accessibilityHidden(true)
                }
                Button(action: item.action) {
                    Text(item.words)
                        .rText(.metaLine)
                        .foregroundStyle(RColor.textLabel)
                        .padding(.horizontal, RDimension.space2)
                        .frame(minHeight: RDimension.sizeTouchTarget)
                        .contentShape(Rectangle())
                }
                // words and links dim when pressed (`RPressKind.dim`)
                .rPress(kind: .dim)
                .accessibilityLabel(item.spoken)
                .accessibilityIdentifier(item.id)
                .transition(.opacity.animation(RMotion.standard(RNumber.motionDurationBase)))
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.8) // literal-ok: one line at the largest text sizes, shrunk a little, never wrapped
        .frame(maxWidth: .infinity, minHeight: RDimension.sizeTouchTarget)
        .animation(RMotion.standard(RNumber.motionDurationBase), value: items.map(\.id))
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

    private func paste() {
        // our tap reads the text (iOS asks the person once), then the model takes what looks like a link or a code
        guard let text = UIPasteboard.general.string else { return }
        if model.paste([text]) {
            pasteOffered = false
        }
    }

    /// A link, or a short word that could be a code, is on the pasteboard: patterns only, no prompt.
    private func detect() async {
        let board = UIPasteboard.general
        guard board.hasStrings else {
            pasteOffered = false
            return
        }
        let patterns = await (try? board.detectedPatterns(for: [\.probableWebURL, \.probableWebSearch])) ?? []
        pasteOffered = !patterns.isEmpty
    }
}
