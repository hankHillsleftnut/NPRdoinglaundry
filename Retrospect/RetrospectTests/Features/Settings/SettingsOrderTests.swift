//
//  SettingsOrderTests.swift
//  G.settings-order and G.appearance (changes 25 and 26, F92 F88; Paper "6 · Settings", frame 1).
//
import Foundation
@testable import Retrospect
import Testing

@MainActor
struct SettingsOrderTests {
    @Test("report and delete right under the back arrow, then appearance, then the pages (F92)")
    func order() {
        #expect(SettingsHubV0Page.order == [.report, .delete, .appearance, .pages])
        #expect(SettingsHubV0Page.parts(report: true, delete: true) == [.report, .delete, .appearance, .pages])
        // a part with nothing behind it is left out; the rest keep their order
        #expect(SettingsHubV0Page.parts(report: true, delete: false) == [.report, .appearance, .pages])
        #expect(SettingsHubV0Page.parts(report: false, delete: false) == [.appearance, .pages])
    }

    @Test("the line over the big sign out names the provider, in the words the account page used")
    func signOutLine() {
        #expect(SettingsHubV0Page.signOutLine(provider: "apple") == "signed in with apple. your entries stay; sign back in any time.")
        #expect(SettingsHubV0Page.signOutLine(provider: nil) == "your entries stay; sign back in any time.")
    }

    @Test("one Log Out: the settings page holds it; the live account page shows none")
    func oneSignOut() throws {
        typealias Scan = ReleaseRouteTableTests
        func code(_ path: String) throws -> String {
            try Scan.stripped(String(contentsOf: Scan.appRoot.appendingPathComponent(path), encoding: .utf8))
        }
        let hub = try code("Features/Settings/Hub/SettingsHubV0Page.swift")
        #expect(hub.contains("SignOutSheet(flow: signOut"))
        #expect(hub.contains("} danger: {"))
        let live = try code("Features/Account/LiveAccountPage.swift")
        #expect(live.contains("flow: nil, signOutInHub: true"))
        #expect(!live.contains("LiveSignOutFlow"))
        let root = try code("Features/Settings/Live/LiveSettingsRoot.swift")
        #expect(root.contains("LiveSettingsHub(open:"))
        #expect(!root.contains("SettingsHubV0Page("))
    }

    @Test("appearance: light, dark or auto, saved on the phone; auto follows the phone")
    func appearance() throws {
        #expect(AppearancePreference.allCases.map(\.rawValue) == ["light", "dark", "auto"])
        #expect(AppearancePreference.light.style == .light)
        #expect(AppearancePreference.dark.style == .dark)
        #expect(AppearancePreference.auto.style == .unspecified)
        let defaults = try #require(UserDefaults(suiteName: "G.appearance.\(UUID().uuidString)"))
        #expect(AppearancePreference.saved(in: defaults) == .auto)
        defaults.set("dark", forKey: AppearancePreference.key)
        #expect(AppearancePreference.saved(in: defaults) == .dark)
        defaults.set("sepia", forKey: AppearancePreference.key)
        #expect(AppearancePreference.saved(in: defaults) == .auto)
    }
}
