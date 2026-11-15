//
//  LiveSettingsHub.swift
//  G.settings-order (change 25, F92): the settings page on the real platform. Sign out, "send a report" and the
//  shake moved here from the account page (moved, not copied: the app keeps exactly one Log Out, LO.move), so this
//  is where the live sign-out flow and report sender are made, as LiveAccountPage made them before:
//  APP-ROOT / P33: how many entries haven't sent is read before the button shows, so the sheet opens with the truth.
//  DG.6.mount: the report rows use the live sender on the person's open outbox, rebuilt when that outbox changes
//  (another sign-in) and gone when it closes, so a row is never a dead control.
//
import SwiftUI

struct LiveSettingsHub: View {
    let open: (SettingsRoute) -> Void
    let openInvite: () -> Void
    let back: () -> Void
    @Environment(Platform.AppEnvironment.self) private var platform
    @State private var flow: LiveSignOutFlow?
    @State private var reportSender: Platform.Diagnostics.LiveReportSender?
    @State private var storedProvider: Session.Provider = .unknown

    private var provider: Session.Provider {
        if let signedInWith = platform.person?.accountData.state.account?.signedInWith,
           signedInWith != .unknown {
            return Session.Provider(rawValue: signedInWith.rawValue) ?? .unknown
        }
        return storedProvider
    }

    var body: some View {
        SettingsHubV0Page(
            account: platform.person?.accountData.state.account, open: open, openInvite: openInvite,
            signOut: flow, provider: AccountSettingsPage.provider(for: Backend.Account.SignedInWith(rawValue: provider.rawValue) ?? .unknown),
            back: back
        )
        .environment(\.reportSender, reportSender)
        .onChange(of: reportKey, initial: true) {
            reportSender = LiveReportMount.sender(for: platform, provider: provider)
        }
        .task(id: platform.person.map(ObjectIdentifier.init)) {
            flow = nil
            storedProvider = .unknown
            let person = platform.person
            let credentials = await platform.session.signedInCredentials
            let made = await LiveSignOutFlow.make(platform: platform)
            guard !Task.isCancelled, platform.person === person else { return }
            storedProvider = credentials?.provider ?? .unknown
            flow = made
            await person?.accountData.load()
        }
    }

    /// What the sender is built from: which outbox is open, and whether someone is signed in.
    private var reportKey: ReportKey {
        ReportKey(
            outbox: platform.outbox.map(ObjectIdentifier.init),
            signedIn: LiveReportMount.account(in: platform.sessionState, provider: provider) != nil,
            provider: provider
        )
    }

    private struct ReportKey: Equatable {
        let outbox: ObjectIdentifier?
        let signedIn: Bool
        let provider: Session.Provider
    }
}
