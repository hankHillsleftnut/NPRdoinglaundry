import SwiftUI

/// Only settings backed by the person's live account are offered in V0.
/// F354 (founder, 16 Nov, supersedes F92's order: "send a report, shake to send a report should all be at the bottom.
/// Delete account should be at the bottom ... and then at the top it should be light dark auto"): top to bottom,
/// Appearance (light, dark, auto); the pages (daily brief, sources, account, invite); send a report and shake to
/// send a report; delete account, the last row. The big sign out stays at the foot of the page, with a lot of space
/// above it and its line of reassurance over it (G.settings-order, F88).
/// Audit H2 (F626, 3 Dec): the privacy policy and terms of use (in-app browser sheet) sit over delete account once their site
/// is set (`LegalLinks`); until then the part is left out, never a dead row.
struct SettingsHubV0Page: View {
    struct Row: Equatable {
        let title: String
        let symbol: String
        let identifier: String
    }

    /// The page's parts. Sign out is not a part: it sits at the foot, under all of them.
    enum Part: Equatable {
        case report, legal, delete, appearance, pages, sounds, lock
    }

    /// The page, top to bottom (F354).
    /// F382: "interface sounds" (the session cues) sits under the pages, over the report rows.
    /// LOCK (2 Dec): the Face ID lock sits under the sounds.
    static let order: [Part] = [.appearance, .pages, .sounds, .lock, .report, .legal, .delete]

    /// The rows the body draws, in order. The body builds from this, so the constant and the screen cannot drift apart.
    static let rows: [SettingsRoute] = [.dailyBrief, .sources, .account]
    /// The kept account, for the value the brief row shows.
    var account: Flows.Account?
    let open: (SettingsRoute) -> Void
    /// The invite row (ST.invite) opens a page of its own on the live root, not a settings route. Nil only while the
    /// person was never given codes (the server's MEMBER_INVITES_PER_PERSON at 0, referrals off): no row at all.
    var openInvite: (() -> Void)?
    /// The sign-out sheet's flow; nil (no button yet) while it is being made.
    var signOut: (any SignOutFlowing)?
    /// "apple", "google": named in the line over the button and in the sheet.
    var provider: String?
    /// The stored sign-in provider, used only until the server's deletion metadata is loaded.
    var signedInWith: Backend.Account.SignedInWith = .unknown
    /// The protected deletion flow; nil leaves the row out while it is being made.
    var deletion: AccountDeletionModel?
    /// The privacy policy and terms pages (audit H2).
    var legal: LegalLinks = .main
    let back: () -> Void

    @Environment(\.reportSender) private var reportSender
    @Environment(\.dynamicTypeSize) private var typeSize
    @AppStorage(AppearancePreference.key) private var appearance = AppearancePreference.auto
    @AppStorage(RSessionSound.settingKey) private var interfaceSounds = true
    @AppStorage(AppLock.settingKey) private var faceIDLock = AppLock.defaultEnabled
    @State private var signingOut = false
    /// Audit H2: the privacy policy or terms, open in the in-app browser sheet.
    @State private var legalPage: LegalPage?

    var body: some View {
        RSheetHost {
            SettingsPageFrame(title: "settings", pinsDanger: true, back: back) {
                ForEach(Self.parts(report: reportSender != nil, legal: !legal.isEmpty, delete: deletion != nil), id: \.self) { part in
                    section(part)
                }
            } danger: {
                if signOut != nil {
                    signOutBlock
                }
            }
            .sendReport(bottomInset: RDimension.spaceScreenMargin)
            .background {
                Color.clear.rSheet(isPresented: $signingOut, detent: SignOutSheet.detent(for: typeSize)) {
                    if let signOut {
                        SignOutSheet(flow: signOut, provider: provider) { signingOut = false }
                    }
                }
            }
            .rDialog(isPresented: dialogShown) {
                RDialog(
                    title: AccountSettingsPage.deleteQuestion,
                    line: AccountSettingsPage.deleteLine(asksApple: deleteAsksApple),
                    confirmTitle: AccountSettingsPage.deleteConfirmTitle,
                    status: AccountSettingsPage.deleteStatus(deletion?.state ?? .idle)
                ) {
                    deletion?.confirm()
                } cancel: {
                    deletion?.cancel()
                }
            }
        }
        .legalPageSheet($legalPage)
        .onChange(of: appearance) { _, picked in
            AppearancePreference.apply(picked)
        }
        .accessibilityIdentifier("screen.settings.hub")
    }

    /// The parts the page shows, in `order`, leaving out the ones with nothing behind them.
    static func parts(report: Bool, legal: Bool = false, delete: Bool) -> [Part] {
        order.filter { part in
            switch part {
            case .report: report
            case .legal: legal
            case .delete: delete
            case .appearance, .pages, .sounds, .lock: true
            }
        }
    }

    @ViewBuilder private func section(_ part: Part) -> some View {
        switch part {
        case .report:
            DiagnosticsSettingsGroup()
        case .legal:
            legalGroup
        case .delete:
            RSettingsGroup {
                RSettingsRow(
                    title: AccountSettingsPage.deleteRowTitle,
                    subline: "your entries, episodes and everything retro knows",
                    symbol: "exclamationmark.circle",
                    trailing: .none,
                    danger: true
                ) {
                    deletion?.ask()
                }
                .accessibilityIdentifier("settings.delete")
            }
        case .appearance:
            SettingsLabelledGroup(label: "appearance") {
                RSegmented(
                    label: "appearance",
                    options: AppearancePreference.allCases.map { (value: $0, title: $0.rawValue) },
                    selection: $appearance
                )
                .padding(.horizontal, RDimension.spaceScreenMargin)
                .padding(.top, RDimension.space1)
                .accessibilityIdentifier("settings.appearance")
            }
        case .sounds:
            RSettingsGroup {
                SettingsSwitchRow(title: "interface sounds", subline: "a soft cue when an episode opens and closes", isOn: $interfaceSounds)
                    .accessibilityIdentifier("settings.interfaceSounds")
            }
        case .lock:
            lockGroup
        case .pages:
            RSettingsGroup(inset: .afterIcon) {
                ForEach(Self.rows, id: \.self) { page in
                    if let row = Self.row(for: page) {
                        RSettingsRow(title: row.title, symbol: row.symbol, trailing: Self.trailing(for: page, account: account)) { open(page) }
                            .accessibilityIdentifier(row.identifier)
                    }
                }
                if let openInvite {
                    RSettingsRow(title: "invite someone", symbol: "envelope", trailing: .nav, action: openInvite)
                        .accessibilityIdentifier("settings.row.invite")
                }
            }
        }
    }

    /// Audit H2: the privacy policy and terms of use, each opening its page in the in-app browser sheet.
    private var legalGroup: some View {
        RSettingsGroup(inset: .afterIcon) {
            if let privacy = legal.privacy {
                RSettingsRow(title: "privacy policy", symbol: "hand.raised", trailing: .nav) { legalPage = LegalPage(url: privacy) }
                    .accessibilityIdentifier("settings.row.privacyPolicy")
            }
            if let terms = legal.terms {
                RSettingsRow(title: "terms of use", symbol: "doc.text", trailing: .nav) { legalPage = LegalPage(url: terms) }
                    .accessibilityIdentifier("settings.row.terms")
            }
        }
    }

    /// LOCK (2 Dec): the old app's Face ID setting, the one switch for the new root's lock. Its words follow how
    /// this phone asks (Face ID, Touch ID, the passcode); with no passcode set the lock can't work, and the row
    /// says so.
    private var lockGroup: some View {
        let method = AppLockModel.method
        let secured = AppLockModel.deviceSecured
        return RSettingsGroup {
            SettingsSwitchRow(
                title: AppLock.settingTitle(method),
                subline: AppLock.settingSubline(method, deviceSecured: secured),
                isOn: lockSwitch(deviceSecured: secured)
            )
            .accessibilityIdentifier("settings.faceIDLock")
        }
    }

    /// Turning the lock on is immediate. Turning it off asks for Face ID or the passcode first, and the switch
    /// stays on unless that passes: someone holding the open app can't quietly take the lock away.
    private func lockSwitch(deviceSecured: Bool) -> Binding<Bool> {
        Binding(
            get: { faceIDLock },
            set: { on in
                guard AppLock.asksBeforeSetting(on, deviceSecured: deviceSecured) else {
                    faceIDLock = on
                    return
                }
                Task {
                    if await AppLockModel.confirm(AppLock.turnOffReason) {
                        faceIDLock = false
                    }
                }
            }
        )
    }

    /// Paper 6 · frame 1: the reassurance over a full-width ink pill, inside the margin, at the foot of the page.
    private var signOutBlock: some View {
        VStack(spacing: RDimension.space3) {
            Text(Self.signOutLine(provider: provider))
                .rText(.signOutCaption)
                .foregroundStyle(RColor.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                signOut?.refresh()
                signingOut = true
            } label: {
                Text(AccountSettingsPage.signOutTitle)
                    .rText(.buttonLabel)
                    .foregroundStyle(RColor.textInverse)
                    .frame(maxWidth: .infinity, minHeight: RDimension.sizeControlHero)
                    .background(RColor.inkDefault, in: RShape.pill)
                    .contentShape(RShape.pill)
            }
            .rPress()
            .accessibilityIdentifier("settings.signout")
        }
        .padding(.top, RDimension.space4)
        .padding(.horizontal, RDimension.spaceScreenMargin)
    }

    /// The line over the button: the words the account page used (founder-approved), naming the provider.
    static func signOutLine(provider: String?) -> String {
        let providerClause = provider.map { "signed in with \($0). " } ?? ""
        return providerClause + "your entries stay; sign back in any time."
    }

    /// F262 (supersedes F254): everyone let in has their three codes, and the row stays for them, used up or not
    /// (the page says which). It hides only when the door says the person was never given any (referrals off), and
    /// until the first answer, so it never shows and then vanishes; offline or failing, it shows and the page says so.
    static func showsInvite(_ state: InviteListState) -> Bool {
        switch state {
        case .content, .notReady, .noneLeft, .offline, .failed: true
        case .loading, .noneYet: false
        }
    }

    static func row(for page: SettingsRoute) -> Row? {
        switch page {
        case .dailyBrief: Row(title: "daily brief", symbol: "sun.horizon", identifier: "settings.row.dailyBrief")
        case .sources: Row(title: "sources", symbol: "circle.grid.2x2", identifier: "settings.row.sources")
        case .account: Row(title: "account", symbol: RTab.you.symbol, identifier: "settings.row.account")
        case .source, .privacy, .howStraight, .voice, .learned: nil
        }
    }

    /// The brief row shows whether the brief is on; every other row is plain navigation.
    static func trailing(for page: SettingsRoute, account: Flows.Account?) -> RSettingsRow.Trailing {
        page == .dailyBrief ? .value(briefValue(account?.briefEnabled)) : .nav
    }

    static func briefValue(_ enabled: Bool?) -> String {
        switch enabled {
        case true?: "on"
        case false?: "off"
        case nil: ""
        }
    }

    var deleteAsksApple: Bool {
        let knownProvider = (account?.signedInWith).flatMap { $0 == .unknown ? nil : $0 }
        return Session.AccountDeletion.asksApple(
            needsAppleConfirmation: account?.needsAppleConfirmation, signedInWith: knownProvider ?? signedInWith
        )
    }

    var dialogShown: Binding<Bool> {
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
}
