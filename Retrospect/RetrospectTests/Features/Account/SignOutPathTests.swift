import Foundation
@testable import Retrospect
import SwiftUI
import Testing

/// LO.move: the app has exactly one Log Out path from the release root (R8, App Store 5.1.1; GOAL hard
/// rule "one Log Out at every merge"). Source walk, code only (comments and strings stripped), like
/// SandboxFenceTests. Every later bite that touches sign-out edits these pinned lists on purpose.
struct SignOutPathTests {
    typealias Scan = ReleaseRouteTableTests

    /// The privacy page's live visit: the one place outside settings that makes the sign-out flow and the deletion.
    static let privacyVisit = "Features/FirstRun/LiveFirstRunHost.swift"
    /// The privacy page's two ways out: settings' sheet and dialog, drawn over the privacy page.
    static let privacyWayOut = "Features/FirstRun/Privacy/PrivacyWayOut.swift"

    /// The settings stack owns the one live account destination.
    static let accountPageMount = "Features/Settings/Live/LiveSettingsRoot.swift"

    private static func code() -> [(path: String, text: String)] {
        Scan.swiftFiles(in: Scan.appRoot).map { ($0.path, Scan.stripped($0.text)) }
    }

    private static func inSandbox(_ path: String) -> Bool {
        SandboxFenceTests.isSandbox(path) || path.hasPrefix("Features/Launcher/") || path.hasPrefix("Sandbox/")
            || path.contains("DesignSystemV2/RLab")
    }

    /// One entry per matching call site (a path repeats once per match), so a second mount in the same file
    /// is counted. `pattern` is a regular expression.
    static func sites(matching pattern: String, in files: [(path: String, text: String)]) -> [String] {
        files.flatMap { file -> [String] in
            let count = file.text.ranges(of: try! Regex(pattern)).count
            return Array(repeating: file.path, count: count)
        }.sorted()
    }

    private static func sites(matching pattern: String, outsideSandbox: Bool = true) -> [String] {
        sites(matching: pattern, in: code().filter { !(outsideSandbox && inSandbox($0.path)) })
    }

    private static func files(naming needle: String, outsideSandbox: Bool = true) -> [String] {
        code().filter { $0.text.contains(needle) && !(outsideSandbox && inSandbox($0.path)) }.map(\.path).sorted()
    }

    @Test("exactly one call site outside the sandbox mounts LiveAccountPage")
    func oneAccountPageMount() {
        #expect(Self.sites(matching: #"\bLiveAccountPage\s*[({]"#) == [Self.accountPageMount])
    }

    @Test("two mounts in one file, or a parenthesised mount, are both counted")
    func countsCallSites() {
        let two = [
            (path: "A.swift", text: "LiveAccountPage { x }\nLiveAccountPage(onClose: y)"),
            (path: "B.swift", text: "struct LiveAccountPage: View {"),
        ]
        #expect(Self.sites(matching: #"\bLiveAccountPage\s*[({]"#, in: two) == ["A.swift", "A.swift"])
    }

    /// G.settings-order (change 25, F92): sign out moved from the account page to the settings page, so the one
    /// live flow is built there now, and the account page builds none.
    /// App Review 5.1.1(v) (29 Dec): the privacy page offers the same flow once "not now" was pressed, so its live
    /// visit builds one too (the same `make`, the same sheet): still one Log Out path, reached from two pages.
    @Test("LiveSignOutFlow.make is built by the settings page and the privacy visit only, once each")
    func oneFlowBuilder() {
        #expect(Self.sites(matching: #"LiveSignOutFlow\.make\("#, outsideSandbox: false) == [
            Self.privacyVisit,
            "Features/Settings/Live/LiveSettingsHub.swift",
        ])
    }

    @Test("logOut(confirmed:) callers are the sign-out flow and the paused page, once each")
    func logOutCallers() {
        #expect(Self.sites(matching: #"\.logOut\(confirmed:"#, outsideSandbox: false) == [
            "Features/Account/LiveSignOutFlow.swift",
            "Features/SignIn/HoldingViews.swift",
        ])
    }

    @Test("the drawer foot opens the account page")
    func footOpensAccount() throws {
        let foot = try #require(Self.code().first { $0.path == "Features/Entries/Drawer/Components/DrawerFoot.swift" })
        #expect(foot.text.contains("openAccount"))
        #expect(!foot.text.contains("openSettings"))
    }

    @Test("the foot's way in is live: the journal root fills openAccount with the presenter's show, and the drawer gets it")
    func footWayInIsNotInert() throws {
        // The journal owns the presenter and cover; the settings stack mounts the account destination.
        let root = try #require(Self.code().first { $0.path == "Features/Journal/LiveJournalRoot.swift" })
        // the environment value is set to an action that shows the account page (not the inert default)
        #expect(root.text.contains(#".environment(\.openAccount) { [account] in account.show() }"#))
        #expect(root.text.contains("LiveSettingsRoot {"))
        // the drawer is handed that action, never a literal no-op
        #expect(root.text.contains("openAccount: openAccount"))
        #expect(!root.text.contains("openAccount: {}"))
        // the cover's page clears the sheet-host mark, or sign out's sheet would never draw (review-LO.move)
        #expect(root.text.contains(#".environment(\.rSheetHostAbove, false)"#))
        let drawer = try #require(Self.code().first { $0.path == "Features/Entries/Drawer/DrawerPage.swift" })
        #expect(drawer.text.contains("DrawerFoot(onHomeIndicator: onHomeIndicator, openAccount: openAccount)"))
    }

    @Test("tapping the foot's action opens the account page")
    @MainActor
    func footActionShowsAccount() {
        let presenter = AccountPresenter()
        var values = EnvironmentValues()
        values.openAccount = { presenter.show() }
        let openAccount = values.openAccount
        #expect(!presenter.isShown)
        openAccount()
        #expect(presenter.isShown)
    }

    @Test("(v) one protected deletion factory, mounted live at the settings hub and at the privacy visit")
    func oneDeletePath() {
        #expect(Self.files(naming: "deleteAccount(apple:", outsideSandbox: false) == [
            "Features/Account/LiveAccountPage.swift",
            "Platform/Session/AccountDeletion.swift",
        ])
        #expect(Self.files(naming: "finishAccountDeletion()", outsideSandbox: false) == [
            "Features/Account/LiveAccountPage.swift",
            "Platform/Session/AccountDeletion.swift",
        ])
        #expect(Self.sites(matching: #"AccountDeletionModel\.make\("#, outsideSandbox: false) == [
            Self.privacyVisit,
            "Features/Settings/Live/LiveSettingsHub.swift",
        ])
        let hub = Self.code().first { $0.path == "Features/Settings/Live/LiveSettingsHub.swift" }?.text ?? ""
        #expect(hub.contains("deletion: deletion"), "the live hub hands its retained model to the settings row")
        #expect(hub.contains(".onChange(of: deletion?.state == .goodbye)"))
        #expect(hub.contains("goodbye.wrappedValue = shown"), "the existing root covers settings until the session finishes")
        let page = Self.code().first { $0.path == "Features/Account/LiveAccountPage.swift" }?.text ?? ""
        #expect(page.contains("flow: nil, signOutInHub: true"))
        #expect(!page.contains("@State private var deletion"))
        let controls = Self.code().first { $0.path == "Features/Settings/Trust/AccountSettingsPage.swift" }?.text ?? ""
        #expect(controls.contains("if !signOutInHub, Self.showsDelete(deletion: deletion)"))
        let settings = Self.code().first { $0.path == "Features/Settings/Hub/SettingsHubV0Page.swift" }?.text ?? ""
        #expect(settings.contains(".rDialog(isPresented: dialogShown)"))
        #expect(settings.contains("deletion?.confirm()"))
        #expect(settings.contains("AccountSettingsPage.deleteStatus(deletion?.state ?? .idle)"))
        let files = Scan.swiftFiles(in: Scan.appRoot)
        #expect(files.filter { $0.text.contains("\"account.delete\"") }.map(\.path).sorted() == [
            "Features/Settings/Trust/AccountSettingsPage.swift",
        ])
        #expect(files.filter { $0.text.contains("\"settings.delete\"") }.map(\.path).sorted() == [
            "Features/Settings/Hub/SettingsHubV0Page.swift",
        ])
    }

    /// App Review 5.1.1(v) (29 Dec): someone who will not agree to the companies' list can still sign out or delete
    /// their account from the privacy page. It is settings' sheet, settings' dialog and settings' models: no second
    /// sign-out or deletion is written there, and the root (which outlives the erased page) says the goodbye.
    @Test("the privacy page's ways out are the settings flows: same sheet, same dialog, same models, no path of its own")
    func privacyWayOutReusesSettings() throws {
        let wayOut = try #require(Self.code().first { $0.path == Self.privacyWayOut }).text
        #expect(wayOut.contains("SignOutSheet(flow: flow, provider: wayOut.provider)"))
        #expect(wayOut.contains("SignOutSheet.detent(for: typeSize)"))
        #expect(wayOut.contains(".rDialog(isPresented: deleteShown)"))
        #expect(wayOut.contains("AccountSettingsPage.deleteLine(asksApple: wayOut.deleteAsksApple)"))
        #expect(wayOut.contains("AccountSettingsPage.deleteStatus(wayOut.deletion?.state ?? .idle)"))
        #expect(wayOut.contains("wayOut.deletion?.confirm()"))
        // settings' own words, by name, never typed again
        for words in ["signOutTitle", "deleteRowTitle", "deleteQuestion", "deleteConfirmTitle"] {
            #expect(wayOut.contains("AccountSettingsPage.\(words)"), "\(words) comes from the settings page")
        }
        for own in ["logOut(", "deleteAccount(", "finishAccountDeletion(", "Platform.AppEnvironment"] {
            #expect(!wayOut.contains(own), "the page's ways out never reach the platform themselves: \(own)")
        }
        let page = try #require(Self.code().first { $0.path == "Features/FirstRun/Privacy/PrivacyPage.swift" }).text
        #expect(page.contains("PrivacyWayOutPresenting(wayOut: wayOut, signingOut: $signingOut)"))
        #expect(page.contains("model.wayOutOpened()"), "reading aloud stops when either opens")
        #expect(page.ranges(of: "model.wayOutOpened()").count == 2, "for sign out and for delete account")
        let visit = try #require(Self.code().first { $0.path == Self.privacyVisit }).text
        #expect(visit.contains("accountLeaving(made)"), "the deletion model is handed to the root as it is made")
        let root = try #require(Self.code().first { $0.path == "Features/SignIn/NewAppRoot.swift" }).text
        #expect(root.contains(#".environment(\.accountLeaving) { leaving = $0 }"#))
        #expect(root.contains("if leaving?.state == .goodbye"), "the root covers itself with the goodbye")
        #expect(root.contains("leaving = nil"), "and lets it go when the session ends")
    }

    @Test("the privacy page offers a way out only when its flow exists: never a dead control")
    @MainActor
    func privacyWayOutOffersOnlyWhatExists() {
        #expect(PrivacyWayOut().isEmpty)
        #expect(PrivacyWayOut().count == 0)
        let flow = SampleSignOutFlow(unsent: 0)
        let deletion = AccountDeletionModel.sample()
        #expect(PrivacyWayOut(signOut: flow).count == 1)
        #expect(PrivacyWayOut(deletion: deletion).count == 1)
        let both = PrivacyWayOut(signOut: flow, provider: "apple", deletion: deletion)
        #expect(!both.isEmpty)
        #expect(both.count == 2)
        #expect(both.deletion === deletion)
    }

    @Test("the privacy page's delete dialog names apple exactly when the settings page's would")
    @MainActor
    func privacyWayOutAsksAppleAsSettingsDoes() {
        for stored in [Backend.Account.SignedInWith.apple, .google, .unknown] {
            #expect(PrivacyWayOut.asksApple(account: nil, signedInWith: stored)
                == Session.AccountDeletion.asksApple(needsAppleConfirmation: nil, signedInWith: stored))
            for needs in [true, false] {
                let account = Flows.Account(Backend.Account(
                    signedInWith: .google, plan: nil, deletion: .init(needsAppleConfirmation: needs),
                    memberSince: nil, briefEnabled: nil
                ))
                // the server's word wins once the account has loaded, as on the settings page
                #expect(PrivacyWayOut.asksApple(account: account, signedInWith: stored) == needs)
                #expect(PrivacyWayOut.asksApple(account: account, signedInWith: stored)
                    == SettingsHubV0Page(account: account, open: { _ in }, signedInWith: stored, back: {}).deleteAsksApple)
            }
        }
    }

    @Test("the words of the two ways out are the settings page's, lowercase, with no long dash")
    @MainActor
    func wayOutWords() {
        #expect(AccountSettingsPage.signOutTitle == "sign out")
        #expect(AccountSettingsPage.deleteRowTitle == "delete account…")
        #expect(AccountSettingsPage.deleteQuestion == "delete your account?")
        #expect(AccountSettingsPage.deleteConfirmTitle == "delete account")
        let words = [
            AccountSettingsPage.signOutTitle, AccountSettingsPage.deleteRowTitle, AccountSettingsPage.deleteQuestion,
            AccountSettingsPage.deleteConfirmTitle, AccountSettingsPage.deleteLine(asksApple: true), AccountSettingsPage.deleteLine(asksApple: false),
        ]
        #expect(words.allSatisfy { !$0.contains("\u{2014}") && $0 == $0.lowercased() })
    }
}
