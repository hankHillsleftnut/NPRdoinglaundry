//
//  SettingsOrderTests.swift
//  G.settings-order and G.appearance (changes 25 and 26, F92 F88; Paper "6 · Settings", frame 1).
//
import Foundation
@testable import Retrospect
import Testing

@MainActor
struct SettingsOrderTests {
    @Test("appearance at the top, then the pages, sounds, the Face ID lock, the report rows, privacy and terms, and delete account the last row (F354, F382, H2)")
    func order() {
        #expect(SettingsHubV0Page.order == [.appearance, .pages, .sounds, .lock, .report, .legal, .delete])
        #expect(SettingsHubV0Page.parts(report: true, legal: true, delete: true) == [.appearance, .pages, .sounds, .lock, .report, .legal, .delete])
        #expect(SettingsHubV0Page.parts(report: true, delete: true) == [.appearance, .pages, .sounds, .lock, .report, .delete])
        #expect(SettingsHubV0Page.rows == [.dailyBrief, .sources, .account])
        // a part with nothing behind it is left out; the rest keep their order
        #expect(SettingsHubV0Page.parts(report: true, delete: false) == [.appearance, .pages, .sounds, .lock, .report])
        #expect(SettingsHubV0Page.parts(report: false, delete: false) == [.appearance, .pages, .sounds, .lock])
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

    @Test("the hub dialog asks and cancels the same protected deletion model")
    func deletionDialogUsesModel() {
        let model = AccountDeletionModel.sample()
        let hub = SettingsHubV0Page(open: { _ in }, deletion: model, back: {})
        #expect(hub.deletion === model)
        #expect(!hub.dialogShown.wrappedValue)
        hub.dialogShown.wrappedValue = true
        #expect(model.state == .asking)
        hub.dialogShown.wrappedValue = false
        #expect(model.state == .idle)
        let unavailable = SettingsHubV0Page(open: { _ in }, back: {})
        unavailable.dialogShown.wrappedValue = true
        #expect(!unavailable.dialogShown.wrappedValue)
    }

    @Test("the hub keeps a refusal open for retry and closes only for the protected goodbye")
    func deletionRefusalAndGoodbye() async {
        let fake = DeletionPorts([.offline, .deleted])
        let model = AccountDeletionModel(ports: fake.ports)
        let hub = SettingsHubV0Page(open: { _ in }, deletion: model, back: {})
        hub.dialogShown.wrappedValue = true
        model.confirm()
        await model.finished()
        #expect(model.state == .problem(.offline))
        #expect(hub.dialogShown.wrappedValue)
        #expect(fake.finishCalls == 0)
        model.confirm()
        await observedUntil { model.state == .goodbye }
        #expect(!hub.dialogShown.wrappedValue)
        #expect(fake.finishCalls == 0, "the existing goodbye dwell still precedes session finishing")
        #expect(fake.deleteCalls == 2)
        fake.clock.open()
        await model.finished()
        #expect(fake.finishCalls == 1)
    }

    @Test("the hub Apple line follows server metadata, then the actual stored sign-in provider")
    func deletionAppleLine() {
        for (provider, asks) in [(Backend.Account.SignedInWith.apple, true), (.google, false), (.unknown, true)] {
            let unloaded = SettingsHubV0Page(open: { _ in }, signedInWith: provider, back: {})
            #expect(unloaded.deleteAsksApple == asks)
            for needsApple in [false, true] {
                let account = Flows.Account(Backend.Account(
                    signedInWith: provider, plan: nil, deletion: .init(needsAppleConfirmation: needsApple),
                    memberSince: nil, briefEnabled: nil
                ))
                let loaded = SettingsHubV0Page(account: account, open: { _ in }, signedInWith: provider, back: {})
                #expect(loaded.deleteAsksApple == needsApple)
            }
        }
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

/// F355: every divider is exactly one device pixel thick, so two of them can never differ.
@MainActor
struct RHairlineThicknessTests {
    @Test("one device pixel on every screen; a full point with Increase Contrast")
    func onePixel() {
        #expect(RHairline.thickness(scale: 3, increased: false) * 3 == 1)
        #expect(RHairline.thickness(scale: 2, increased: false) * 2 == 1)
        #expect(RHairline.thickness(scale: 0, increased: false) == 1, "an unknown scale is one point, never a division by zero")
        #expect(RHairline.thickness(scale: 3, increased: true) == RDimension.sizeBorderDefault)
    }
}
