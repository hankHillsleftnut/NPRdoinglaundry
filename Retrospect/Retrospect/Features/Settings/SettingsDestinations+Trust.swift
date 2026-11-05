//
//  SettingsDestinations+Trust.swift
//  V2.settings, second half (ST-5 … ST-9): owned by the second settings builder, so the two halves
//  never edit the same file. Each case returns its page once that page is built; until then nil,
//  and ST-1's row for it does nothing (listed in the PR). ST-9 is built beside the shipping
//  AccountPage (lease held, ST-D27): AccountSettingsPage. Built: ST-6 how straight, ST-8 what
//  i've learned (B1), ST-5 privacy, ST-7 voice and listening (B2).
//
import SwiftUI

extension SettingsDestinations {
    static func trust(_ page: SettingsRoute, in context: Context) -> AnyView? {
        switch page {
        case .account:
            // no sign-out flow → the row stays inert, like the other unbuilt rows
            trustData(context).flatMap { data in
                signOutFlow(context).map { AnyView(AccountSettingsPage(
                    plan: data.plan,
                    signedInWith: context.signedInWith,
                    flow: $0,
                    delete: { try await data.deleteAccount() },
                    back: context.back
                )) }
            }
        case .privacy:
            trustData(context).map { AnyView(SettingsPrivacyPage(data: $0, back: context.back)) }
        case .voice:
            trustData(context).map { AnyView(VoiceListeningPage(data: $0, back: context.back)) }
        case .howStraight:
            trustData(context).map { AnyView(HowStraightPage(data: $0, back: context.back)) }
        case .learned:
            // too early / off are undrawn (ST-D25): the row stays inert rather than open an empty page
            trustData(context).flatMap { data in
                LearnedPage.hasContent(data.learned) ? AnyView(LearnedPage(data: data, back: context.back)) : nil
            }
        case .dailyBrief, .sources, .source:
            // the first half's pages (SettingsDestinations.first)
            nil
        }
    }

    /// ST-9's sign-out flow: the host's. In a debug build the page's own sample stands in when the host
    /// has none (the launcher's stack), so ST-9 still opens there; release code knows no sample (ATT.1).
    private static func signOutFlow(_ context: Context) -> (any SignOutFlowing)? {
        #if DEBUG
        context.signOut ?? SampleSignOutFlow(unsent: 0)
        #else
        context.signOut
        #endif
    }

    /// The second half's values, when the settings data carries them (the sample does; live data will).
    private static func trustData(_ context: Context) -> (any Flows.SettingsData & Flows.SettingsTrustData)? {
        context.data as? any Flows.SettingsData & Flows.SettingsTrustData
    }
}
