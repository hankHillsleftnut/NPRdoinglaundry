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
    /// The live subscription rows (manage, restore); nil on sample pages, where the two rows stay inert.
    let subscription: SubscriptionSettingsModel?
    let deletion: AccountDeletionModel?
    /// Nil on the live page reached from settings, which holds the one sign out (change 25).
    let flow: (any SignOutFlowing)?
    let provider: String?
    /// How the person signed in, as far as the page knows: the account's own word, else the session's.
    let signedInWith: Backend.Account.SignedInWith
    let back: () -> Void
    /// G.settings-order (change 25, F92): sign out, the report rows and delete live on the settings page now, so the
    /// account page reached from it shows the plan and how long you've been here, not a second sign out.
    var signOutInHub = false
    @State private var signingOut = false
    /// Taps on sign out, for the ink icon's tap motion (the arrow leaves through the door).
    @State private var signOutTaps = 0
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.reportSender) private var reportSender
    @Environment(\.openURL) private var openURL

    init(
        account: Flows.Account?,
        signedInWith: Backend.Account.SignedInWith = .unknown,
        flow: (any SignOutFlowing)?,
        deletion: AccountDeletionModel? = nil,
        signOutInHub: Bool = false,
        subscription: SubscriptionSettingsModel? = nil,
        back: @escaping () -> Void
    ) {
        self.signOutInHub = signOutInHub
        self.subscription = subscription
        self.account = account
        plan = account?.plan
        let knownProvider = (account?.signedInWith).flatMap { $0 == .unknown ? nil : $0 }
        provider = Self.provider(for: knownProvider ?? signedInWith)
        self.signedInWith = knownProvider ?? signedInWith
        self.deletion = deletion
        self.flow = flow
        self.back = back
    }

    /// The tabled settings stack and launcher supply their existing plan and delete action explicitly.
    init(
        plan: Flows.Settings.Plan?,
        signedInWith: Backend.Account.SignedInWith = .unknown,
        flow: any SignOutFlowing,
        deletion: AccountDeletionModel?,
        back: @escaping () -> Void
    ) {
        account = nil
        self.plan = plan
        subscription = nil
        provider = Self.provider(for: signedInWith)
        self.signedInWith = signedInWith
        self.flow = flow
        self.deletion = deletion
        self.back = back
    }

    static func showsPlan(account: Flows.Account?) -> Bool {
        account?.plan != nil
    }

    /// "your plan" is shown when there is a plan to name, or live rows to manage and restore one (App Review:
    /// restore and manage must be reachable whether or not a plan is known).
    static func showsPlanGroup(plan: Flows.Settings.Plan?, subscription: SubscriptionSettingsModel?) -> Bool {
        plan != nil || subscription != nil
    }

    static func showsDelete(deletion: AccountDeletionModel?) -> Bool {
        deletion != nil
    }

    /// The dialog's second line: it says apple's confirmation comes first exactly when the deletion will ask apple
    /// (`Session.AccountDeletion.asksApple`, the same decision the deletion makes).
    static func deleteLine(asksApple: Bool) -> String {
        let line = "this removes your entries, episodes and everything retro knows. it can't be undone."
        return asksApple ? "\(line) you'll confirm with apple first." : line
    }

    /// The server's word once the account has loaded; before that, the page's own provider (the account's, else the
    /// session's), as the deletion falls back.
    var deleteAsksApple: Bool {
        Session.AccountDeletion.asksApple(needsAppleConfirmation: account?.needsAppleConfirmation, signedInWith: signedInWith)
    }

    static func deleteStatus(_ state: AccountDeletionModel.State) -> RDialog.Status {
        switch state {
        case .deleting, .goodbye: .pending
        case let .problem(problem): .error(message: problem.line)
        case .idle, .asking: .rest
        }
    }

    private var dialogShown: Binding<Bool> {
        Binding(
            get: { deletion?.showsDialog ?? false },
            set: { shown in
                if shown {
                    deletion?.ask()
                } else {
                    deletion?.cancel()
                }
            }
        )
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
                if Self.showsPlanGroup(plan: plan, subscription: subscription) {
                    SettingsLabelledGroup(label: "your plan") {
                        RSettingsGroup {
                            if let plan {
                                SettingsControlFrame(title: plan.name, subline: Self.renewal(plan)) { EmptyView() }
                            }
                            if let subscription {
                                RSettingsRow(title: "manage subscription", subline: "in apple settings", trailing: .external) {
                                    Task { await subscription.manage { openURL($0) } }
                                }
                                .accessibilityIdentifier("account.manage")
                                RSettingsRow(
                                    title: "restore purchases",
                                    subline: subscription.restoreLine,
                                    trailing: .none,
                                    error: subscription.restoreFailed,
                                    // busy, not gone: the line under it says "restoring"
                                    disabled: subscription.isRestoring
                                ) {
                                    Task { await subscription.restore() }
                                }
                                .accessibilityIdentifier("account.restore")
                            } else {
                                SettingsInertRow(title: "manage subscription", subline: "in apple settings", leavesApp: true)
                                    .accessibilityIdentifier("account.manage")
                                SettingsInertRow(title: "restore purchases")
                                    .accessibilityIdentifier("account.restore")
                            }
                        }
                    }
                    // VoiceOver hears what restore came to; one buzz when it fails
                    .onChange(of: subscription?.restoreState) {
                        if let line = subscription?.restoreLine {
                            AccessibilityNotification.Announcement(line).post()
                        }
                    }
                    .rErrorHaptic(isFailing: subscription?.restoreFailed ?? false)
                    .animation(reduceMotion ? RMotion.standard(RNumber.motionDurationFast) : RMotion.snappy, value: subscription?.restoreState)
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
                if !signOutInHub, Self.showsDelete(deletion: deletion) {
                    RSettingsRow(
                        title: "delete account…",
                        subline: "your entries, episodes and everything retro knows",
                        symbol: "exclamationmark.circle",
                        trailing: .none,
                        danger: true
                    ) {
                        deletion?.ask()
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
            .rDialog(isPresented: dialogShown) {
                RDialog(
                    title: "delete your account?",
                    line: Self.deleteLine(asksApple: deleteAsksApple),
                    confirmTitle: "delete account",
                    status: Self.deleteStatus(deletion?.state ?? .idle)
                ) {
                    deletion?.confirm()
                } cancel: {
                    deletion?.cancel()
                }
            }
            #if DEBUG
            .modifier(SettingsLaunchDialogOpen(isPresented: dialogShown))
            #endif
        }
        .accessibilityIdentifier("screen.settings.account")
    }

    /// Paper 1GUK-0 / 1GUJ-0: the full-width raised sign-out button and its caption.
    private var signOutBlock: some View {
        VStack(spacing: RDimension.space2) {
            Button {
                signOutTaps += 1
                signingOut = true
            } label: {
                HStack(spacing: RDimension.space2) {
                    RSymbol(name: "rectangle.portrait.and.arrow.right", tint: RColor.iconDefault, act: signOutTaps)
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
}

#if DEBUG
#Preview("ST-9 account") {
    let data = SampleSettings()
    AccountSettingsPage(plan: data.plan, signedInWith: .apple, flow: SampleSignOutFlow(unsent: 0), deletion: .sample(), back: {})
}
#endif
