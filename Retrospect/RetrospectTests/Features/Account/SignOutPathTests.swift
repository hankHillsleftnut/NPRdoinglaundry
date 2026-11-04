import Foundation
@testable import Retrospect
import Testing

/// LO.move: the app has exactly one Log Out path from the release root (R8, App Store 5.1.1; GOAL hard
/// rule "one Log Out at every merge"). Source walk, code only (comments and strings stripped), like
/// SandboxFenceTests. Every later bite that touches sign-out edits these pinned lists on purpose.
struct SignOutPathTests {
    typealias Scan = ReleaseRouteTableTests

    /// The settings stack owns the one live account destination.
    static let accountPageMount = "Features/Settings/Live/LiveSettingsRoot.swift"

    private static func code() -> [(path: String, text: String)] {
        Scan.swiftFiles(in: Scan.appRoot).map { ($0.path, Scan.stripped($0.text)) }
    }

    private static func inSandbox(_ path: String) -> Bool {
        SandboxFenceTests.isSandbox(path) || path.hasPrefix("Features/Launcher/") || path.hasPrefix("Sandbox/")
            || path.contains("DesignSystemV2/RLab")
    }

    private static func files(naming needle: String, outsideSandbox: Bool = true) -> [String] {
        code().filter { $0.text.contains(needle) && !(outsideSandbox && inSandbox($0.path)) }.map(\.path).sorted()
    }

    @Test("exactly one file outside the sandbox mounts LiveAccountPage")
    func oneAccountPageMount() {
        #expect(Self.files(naming: "LiveAccountPage {") == [Self.accountPageMount])
    }

    @Test("LiveSignOutFlow.make is built by LiveAccountPage only")
    func oneFlowBuilder() {
        #expect(Self.files(naming: "LiveSignOutFlow.make(", outsideSandbox: false) == ["Features/Account/LiveAccountPage.swift"])
    }

    @Test("logOut(confirmed:) callers are the sign-out flow and the paused page, nothing else")
    func logOutCallers() {
        #expect(Self.files(naming: ".logOut(confirmed:", outsideSandbox: false) == [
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

    @Test("(v) deleteAccount(apple: is named by the live account page only; account.delete by the account page only")
    func oneDeletePath() {
        #expect(Self.files(naming: "deleteAccount(apple:", outsideSandbox: false) == [
            "Features/Account/LiveAccountPage.swift",
            "Platform/Session/AccountDeletion.swift",
        ])
        #expect(Self.files(naming: "finishAccountDeletion()", outsideSandbox: false) == [
            "Features/Account/LiveAccountPage.swift",
            "Platform/Session/AccountDeletion.swift",
        ])
        let raw = Scan.swiftFiles(in: Scan.appRoot).filter { $0.text.contains("\"account.delete\"") }.map(\.path).sorted()
        #expect(raw == ["Features/Settings/Trust/AccountSettingsPage.swift"])
    }
}
