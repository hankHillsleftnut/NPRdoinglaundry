//
//  LiveAccountPage.swift
//  APP-ROOT / P33: the account page on the real platform. It reads how many entries haven't sent before the
//  page shows (so the sheet opens with the truth), then hands the sign-out sheet the live flow.
//  DG.6.mount: the page's "send a report" uses the live sender on the person's open outbox, rebuilt when that
//  outbox changes (another sign-in) and gone when it closes, so the row is never a dead control.
//
import SwiftUI

struct LiveAccountPage: View {
    let back: () -> Void
    @Environment(Platform.AppEnvironment.self) private var platform
    @State private var flow: LiveSignOutFlow?
    @State private var reportSender: Platform.Diagnostics.LiveReportSender?
    @State private var deletion: AccountDeletionModel?
    @Environment(\.accountGoodbye) private var goodbye
    @State private var storedProvider: Session.Provider = .unknown

    private var provider: Session.Provider {
        if let signedInWith = platform.person?.accountData.state.account?.signedInWith,
           signedInWith != .unknown {
            return Session.Provider(rawValue: signedInWith.rawValue) ?? .unknown
        }
        return storedProvider
    }

    var body: some View {
        Group {
            if let flow {
                AccountSettingsPage(
                    account: platform.person?.accountData.state.account,
                    signedInWith: Backend.Account.SignedInWith(rawValue: provider.rawValue) ?? .unknown,
                    flow: flow, deletion: deletion, back: back
                )
            } else {
                RColor.backgroundCanvas.ignoresSafeArea()
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .environment(\.reportSender, reportSender)
        .onAppear { deletion = deletion ?? AccountDeletionModel.make(platform: platform) }
        .onChange(of: deletion?.state == .goodbye) { _, shown in goodbye.wrappedValue = shown }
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

@MainActor
extension AccountDeletionModel {
    /// The live ports: Apple's sheet, the platform's deletion, and the platform's finish. This file is the one place
    /// that names them (`SignOutPathTests` (v)); the arguments exist so tests fake Apple and the goodbye's clock.
    static func make(
        platform: Platform.AppEnvironment,
        apple: (() -> any Session.AppleReauthorizing)? = nil,
        sleep: @escaping (Duration) async -> Void = { try? await Task.sleep(for: $0) }
    ) -> AccountDeletionModel {
        AccountDeletionModel(ports: .init(
            delete: { await platform.deleteAccount(apple: $0) },
            finish: { await platform.finishAccountDeletion() },
            apple: apple ?? { Session.SystemAppleReauthorizer() },
            sleep: sleep
        ))
    }
}
