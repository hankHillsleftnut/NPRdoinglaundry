import Foundation
import SwiftUI
@testable import Retrospect
import Testing

/// LO.move: the app has exactly one Log Out path from the release root (R8, App Store 5.1.1; GOAL hard
/// rule "one Log Out at every merge"). Source walk, code only (comments and strings stripped), like
/// SandboxFenceTests. Every later bite that touches sign-out edits these pinned lists on purpose.
struct SignOutPathTests {
    typealias Scan = ReleaseRouteTableTests

    /// The one file that mounts the account page. TODO(FR.b7b): LiveShellRoot owns the cover once the shell
    /// is merged; change this to `Features/Shell/LiveShellRoot.swift` in that bite.
    static let accountPageMount = "Features/Journal/LiveJournalRoot.swift"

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

    @Test("exactly one call site outside the sandbox mounts LiveAccountPage")
    func oneAccountPageMount() {
        #expect(Self.sites(matching: #"\bLiveAccountPage\s*[({]"#) == [Self.accountPageMount])
    }

    @Test("two mounts in one file, or a parenthesised mount, are both counted")
    func countsCallSites() {
        let two = [(path: "A.swift", text: "LiveAccountPage { x }\nLiveAccountPage(onClose: y)"),
                   (path: "B.swift", text: "struct LiveAccountPage: View {")]
        #expect(Self.sites(matching: #"\bLiveAccountPage\s*[({]"#, in: two) == ["A.swift", "A.swift"])
    }

    @Test("LiveSignOutFlow.make is built by LiveAccountPage only")
    func oneFlowBuilder() {
        #expect(Self.sites(matching: #"LiveSignOutFlow\.make\("#, outsideSandbox: false) == ["Features/Account/LiveAccountPage.swift"])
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
        let root = try #require(Self.code().first { $0.path == Self.accountPageMount })
        // the environment value is set to an action that shows the account page (not the inert default)
        #expect(root.text.contains(#".environment(\.openAccount) { [account] in account.show() }"#))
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
}
