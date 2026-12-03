//
//  InviteSettingsPage.swift
//  ST.invite: "invite someone" in settings. Lists the unused invites with a share button each,
//  and says plainly when it is loading, offline, failed, or when there is nothing to send.
//
import SwiftUI

struct InviteSettingsPage: View {
    @State private var model: InviteListModel
    /// Taps per invite's send button, for the ink share icon's tap motion. Keyed by the invite, not its row number:
    /// a reload that shifts the rows must not hand one row's taps to another (the arrow would play untapped).
    @State private var shareTaps: [InviteOffer.ID: Int] = [:]
    let back: () -> Void

    init(model: InviteListModel, back: @escaping () -> Void) {
        _model = State(initialValue: model)
        self.back = back
    }

    static let title = "invite someone"
    static let offline = "you're offline. connect to see your invites."
    static let noneYet = "no invites yet."
    static let noneYetSubline = "when you have some to give, they'll be here."
    static let noneLeft = "none left. you've sent them all."
    static let notReady = "your invites aren't ready to send."
    static let notReadySubline = "try again in a little while."
    static let failed = "retro couldn't load your invites. try again."
    static let caption = "each invite works once. send it with the link, or the code if the link doesn't open the app."

    var body: some View {
        SettingsPageFrame(title: Self.title, back: back) {
            content
                .padding(.horizontal, RDimension.spaceScreenMargin)
        }
        .accessibilityIdentifier("screen.settings.invite")
        .task { await model.load() }
    }

    @ViewBuilder private var content: some View {
        switch model.state {
        case .loading:
            RSkeleton(bars: [nil, 160])
                .accessibilityIdentifier("invite.loading")
        case let .content(offers):
            VStack(spacing: RDimension.space2) {
                ForEach(Array(offers.enumerated()), id: \.element.id) { index, offer in
                    shareButton(offer, number: index + 1)
                }
                Text(Self.caption)
                    .rText(.signOutCaption)
                    .foregroundStyle(RColor.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, RDimension.space2)
            }
        case .noneYet:
            REmptyLine(line: Self.noneYet, subline: Self.noneYetSubline, symbol: "envelope")
                .accessibilityIdentifier("invite.noneYet")
                .rEmptyPage(around: SettingsPageFrame<EmptyView, EmptyView>.around)
        case .noneLeft:
            REmptyLine(line: Self.noneLeft, symbol: "envelope")
                .accessibilityIdentifier("invite.noneLeft")
                .rEmptyPage(around: SettingsPageFrame<EmptyView, EmptyView>.around)
        case .notReady:
            REmptyLine(line: Self.notReady, subline: Self.notReadySubline, symbol: "envelope", action: retry)
                .accessibilityIdentifier("invite.notReady")
                .rEmptyPage(around: SettingsPageFrame<EmptyView, EmptyView>.around)
        case .offline:
            REmptyLine(line: Self.offline, symbol: "wifi.slash", action: retry)
                .accessibilityIdentifier("invite.offline")
                .rEmptyPage(around: SettingsPageFrame<EmptyView, EmptyView>.around)
        case let .failed(message):
            RErrorState(message: message ?? Self.failed) { Task { await model.load() } }
                .accessibilityIdentifier("invite.failed")
                .rEmptyPage(around: SettingsPageFrame<EmptyView, EmptyView>.around)
        }
    }

    private var retry: REmptyLine.Action {
        .init(title: "try again") { Task { await model.load() } }
    }

    private func shareButton(_ offer: InviteOffer, number: Int) -> some View {
        ShareLink(item: offer.shareText, subject: Text("an invite to retrospect")) {
            HStack(spacing: RDimension.space2) {
                RSymbol(name: "square.and.arrow.up", tint: RColor.iconDefault, act: shareTaps[offer.id])
                Text("send invite \(number)")
                    .rText(.signOutLabel)
                    .foregroundStyle(RColor.textPrimary)
            }
            .frame(maxWidth: .infinity, minHeight: RDimension.sizeRowDefault)
            .padding(.horizontal, RDimension.space4)
            .rRaised(RDimension.radiusControl)
        }
        .simultaneousGesture(TapGesture().onEnded { shareTaps[offer.id, default: 0] += 1 })
        .buttonStyle(.plain)
        .accessibilityIdentifier("invite.share.\(number)")
    }
}

/// The page on the live platform: the one client reads the person's invites.
struct LiveInvitePage: View {
    let back: () -> Void
    @Environment(Platform.AppEnvironment.self) private var platform

    var body: some View {
        let client = platform.client
        InviteSettingsPage(
            model: InviteListModel { try await client.send(Backend.Endpoints.InvitesMine()) },
            back: back
        )
    }
}
