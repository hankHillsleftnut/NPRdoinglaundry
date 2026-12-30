//
//  LiveAccountPage.swift
//  APP-ROOT / P33: the account page on the real platform: the plan and how long you've been here.
//  Contract 06 §7: "manage subscription" and "restore purchases" are live here (`SubscriptionSettingsModel`).
//  G.settings-order (change 25, F92): sign out and "send a report" moved to the settings page (LiveSettingsHub),
//  which now makes the live sign-out flow and the report sender; this page shows neither, so there is still one
//  Log Out in the app.
//
import SwiftUI

struct LiveAccountPage: View {
    let back: () -> Void
    @Environment(Platform.AppEnvironment.self) private var platform
    /// The subscription rows for the person signed in now; made again when the person changes.
    @State private var subscription: SubscriptionSettingsModel?

    var body: some View {
        AccountSettingsPage(
            account: platform.person?.accountData.state.account,
            flow: nil, signOutInHub: true, subscription: subscription, back: back
        )
        .toolbar(.hidden, for: .navigationBar)
        .task(id: platform.person.map(ObjectIdentifier.init)) {
            subscription = platform.person.map { SubscriptionSettingsModel.live($0) }
            await platform.person?.accountData.load()
        }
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
