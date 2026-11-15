import SwiftUI

extension RTextStyle {
    /// Paper 1GUL-0: --font-label, --text-body, medium, --tracking-card, --leading-snug.
    static let signOutLabel = RTextStyle(
        family: .label,
        size: RDimension.fontSizeBody,
        weight: .medium,
        tracking: RNumber.fontTrackingCard,
        leading: 1.3,
        relativeTo: .body
    )
    /// Paper 1GUJ-0: --font-text, --text-sm, --leading-snug.
    static let signOutCaption = RTextStyle(
        family: .text,
        size: RDimension.fontSizeSm,
        weight: .regular,
        tracking: RNumber.fontTrackingNone,
        leading: 1.3,
        relativeTo: .caption
    )
}

struct AccountSettingsPage: View {
    let account: Flows.Account?
    let plan: Flows.Settings.Plan?
    let delete: (() async throws -> Void)?
    /// Nil on the live page reached from settings, which holds the one sign out (change 25).
    let flow: (any SignOutFlowing)?
    let provider: String?
    let back: () -> Void
    /// G.settings-order (change 25, F92): sign out, the report rows and delete live on the settings page now, so the
    /// account page reached from it shows the plan and how long you've been here, not a second sign out.
    var signOutInHub = false
    @State private var signingOut = false
    @State private var deleting = false
    @State private var status = RDialog.Status.rest
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.reportSender) private var reportSender

    init(
        account: Flows.Account?,
        signedInWith: Backend.Account.SignedInWith = .unknown,
        flow: (any SignOutFlowing)?,
        delete: (() async throws -> Void)? = nil,
        signOutInHub: Bool = false,
        back: @escaping () -> Void
    ) {
        self.signOutInHub = signOutInHub
        self.account = account
        plan = account?.plan
        let knownProvider = (account?.signedInWith).flatMap { $0 == .unknown ? nil : $0 }
        provider = Self.provider(for: knownProvider ?? signedInWith)
        self.delete = delete
        self.flow = flow
        self.back = back
    }

    /// The tabled settings stack and launcher supply their existing plan and delete action explicitly.
    init(
        plan: Flows.Settings.Plan?,
        signedInWith: Backend.Account.SignedInWith = .unknown,
        flow: any SignOutFlowing,
        delete: (() async throws -> Void)?,
        back: @escaping () -> Void
    ) {
        account = nil
        self.plan = plan
        provider = Self.provider(for: signedInWith)
        self.flow = flow
        self.delete = delete
        self.back = back
    }

    static func showsPlan(account: Flows.Account?) -> Bool {
        account?.plan != nil
    }

    static func showsDelete(delete: (() async throws -> Void)?) -> Bool {
        delete != nil
    }

    static func provider(for provider: Backend.Account.SignedInWith) -> String? {
        switch provider {
        case .apple: "apple"
        case .google: "google"
        case .unknown: nil
        }
    }

    static func memberSince(_ date: Date) -> String {
        let style = Date.FormatStyle(locale: Locale(identifier: "en_US_POSIX"), calendar: Calendar(identifier: .gregorian))
        return "member since \(date.formatted(style.month(.wide).year()).lowercased())"
    }

    var body: some View {
        RSheetHost {
            SettingsPageFrame(title: "account", back: back) {
                if let plan {
                    SettingsLabelledGroup(label: "your plan") {
                        RSettingsGroup {
                            SettingsControlFrame(title: plan.name, subline: Self.renewal(plan)) { EmptyView() }
                            SettingsInertRow(title: "manage subscription", subline: "in apple settings", leavesApp: true)
                                .accessibilityIdentifier("account.manage")
                            SettingsInertRow(title: "restore purchases")
                                .accessibilityIdentifier("account.restore")
                        }
                    }
                }
                if signOutInHub {
                    if let date = account?.memberSince {
                        Text(Self.memberSince(date))
                            .rText(.signOutCaption)
                            .foregroundStyle(RColor.textSecondary)
                            .padding(.horizontal, RDimension.spaceScreenMargin)
                    }
                } else {
                    signOutBlock
                        // Paper 1GUH-0: 24 more above the sign-out block, inside the margin
                        .padding(.top, RDimension.space6)
                        .padding(.horizontal, RDimension.spaceScreenMargin)
                    if reportSender != nil {
                        DiagnosticsSettingsGroup()
                    }
                }
            } danger: {
                if !signOutInHub, Self.showsDelete(delete: delete) {
                    RSettingsRow(
                        title: "delete account…",
                        subline: "your entries, episodes and everything retro knows",
                        symbol: "exclamationmark.circle",
                        trailing: .none,
                        danger: true
                    ) {
                        status = .rest
                        deleting = true
                    }
                    .accessibilityIdentifier("account.delete")
                }
            }
            .sendReport(bottomInset: RDimension.spaceScreenMargin)
            .background {
                Color.clear.rSheet(isPresented: $signingOut, detent: SignOutSheet.detent(for: typeSize)) {
                    if let flow {
                        SignOutSheet(flow: flow, provider: provider) { signingOut = false }
                    }
                }
            }
            .rDialog(isPresented: $deleting) {
                RDialog(
                    title: "delete your account?",
                    line: "this removes your entries, episodes and everything retro knows. it can't be undone.",
                    confirmTitle: "delete account",
                    status: status
                ) {
                    Task { await confirmDelete() }
                } cancel: {
                    deleting = false
                }
            }
            #if DEBUG
            .modifier(SettingsLaunchDialogOpen(isPresented: $deleting))
            #endif
        }
        .accessibilityIdentifier("screen.settings.account")
    }

    /// Paper 1GUK-0 / 1GUJ-0: the full-width raised sign-out button and its caption.
    private var signOutBlock: some View {
        VStack(spacing: RDimension.space2) {
            Button { signingOut = true } label: {
                HStack(spacing: RDimension.space2) {
                    RSymbol(name: "rectangle.portrait.and.arrow.right", tint: RColor.iconDefault)
                    Text("sign out")
                        .rText(.signOutLabel)
                        .foregroundStyle(RColor.textPrimary)
                }
                .frame(maxWidth: .infinity, minHeight: RDimension.sizeRowDefault)
                .padding(.horizontal, RDimension.space4)
                .rRaised(RDimension.radiusControl)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("account.signout")
            Text(signOutCaption)
                .rText(.signOutCaption)
                .foregroundStyle(RColor.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if let date = account?.memberSince {
                Text(Self.memberSince(date))
                    .rText(.signOutCaption)
                    .foregroundStyle(RColor.textSecondary)
                    .multilineTextAlignment(.center)
            }
        }
    }

    var signOutCaption: String {
        let providerClause = provider.map { "signed in with \($0). " } ?? ""
        return providerClause + "your entries stay; sign back in any time."
    }

    /// "renews on 3 march · $239.99"
    static func renewal(_ plan: Flows.Settings.Plan) -> String {
        let style = Date.FormatStyle(locale: Locale(identifier: "en_US_POSIX"), calendar: Calendar(identifier: .gregorian))
        let day = plan.renewsOn.formatted(style.day(.defaultDigits))
        let month = plan.renewsOn.formatted(style.month(.wide)).lowercased()
        return "renews on \(day) \(month) · \(plan.price)"
    }

    private func confirmDelete() async {
        // a second tap before the dialog re-renders does nothing
        guard let delete, status != .pending else { return }
        status = .pending
        do {
            try await delete()
            status = .rest
            deleting = false
        } catch {
            // provisional words, as the RDialog gallery's (ST-D26)
            status = .error(message: "retro couldn't be reached. try again.")
        }
    }
}

#if DEBUG
#Preview("ST-9 account") {
    let data = SampleSettings()
    AccountSettingsPage(plan: data.plan, signedInWith: .apple, flow: SampleSignOutFlow(unsent: 0), delete: { try await data.deleteAccount() }, back: {})
}
#endif
