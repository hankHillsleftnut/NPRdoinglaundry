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
    let openInvite: (() -> Void)?
    let back: () -> Void
    @Environment(Platform.AppEnvironment.self) private var platform
    @State private var flow: LiveSignOutFlow?
    @State private var reportSender: Platform.Diagnostics.LiveReportSender?
    @State private var storedProvider: Session.Provider = .unknown
    @State private var deletion: AccountDeletionModel?
    @Environment(\.accountGoodbye) private var goodbye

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
            signedInWith: Backend.Account.SignedInWith(rawValue: provider.rawValue) ?? .unknown,
            deletion: deletion, back: back
        )
        .environment(\.reportSender, reportSender)
        .onChange(of: deletion?.state == .goodbye) { _, shown in goodbye.wrappedValue = shown }
        .onChange(of: reportKey, initial: true) {
            reportSender = LiveReportMount.sender(for: platform, provider: provider)
        }
        .task(id: platform.person.map(ObjectIdentifier.init)) {
            // A successful deletion erases the local person before its model says goodbye.
            // Keep that in-flight model and its observer through the expected erase transition.
            if platform.person == nil, deletion?.state == .deleting || deletion?.state == .goodbye {
                return
            }
            flow = nil
            deletion = nil
            storedProvider = .unknown
            guard let person = platform.person else { return }
            let credentials = await platform.session.signedInCredentials
            guard !Task.isCancelled, platform.person === person else { return }
            // The delete dialog names the provider before account metadata arrives. Publish that
            // provider before the row becomes available, independently of the outbox's sign-out read.
            storedProvider = credentials?.provider ?? .unknown
            deletion = AccountDeletionModel.make(platform: platform)
            let made = await LiveSignOutFlow.make(platform: platform)
            guard !Task.isCancelled, platform.person === person else { return }
            flow = made
            await person.accountData.load()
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
