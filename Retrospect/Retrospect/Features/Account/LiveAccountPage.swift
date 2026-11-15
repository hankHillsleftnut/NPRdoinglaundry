//
//  LiveAccountPage.swift
//  APP-ROOT / P33: the account page on the real platform: the plan and how long you've been here.
//  G.settings-order (change 25, F92): sign out and "send a report" moved to the settings page (LiveSettingsHub),
//  which now makes the live sign-out flow and the report sender; this page shows neither, so there is still one
//  Log Out in the app.
//
import SwiftUI

struct LiveAccountPage: View {
    let back: () -> Void
    @Environment(Platform.AppEnvironment.self) private var platform

    var body: some View {
        AccountSettingsPage(
            account: platform.person?.accountData.state.account,
            flow: nil, signOutInHub: true, back: back
        )
        .toolbar(.hidden, for: .navigationBar)
        .task(id: platform.person.map(ObjectIdentifier.init)) {
            await platform.person?.accountData.load()
        }
    }
}
