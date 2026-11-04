import Foundation
@testable import Retrospect
import Testing

/// P.split.app: the shared hot files are split so later bites don't collide. The approved route tables are
/// the union of one file per group under `RouteTable/` (a wire bite edits only its group's file); the
/// diagnostics id lists live in `DiagnosticsIds.generated.swift`, so a door bite never touches
/// `Diagnostics.swift`; the launcher registry lists every group once.
@Suite(.timeLimit(.minutes(1)))
struct RouteTableSplitTests {
    /// The values `ReleaseRouteTableTests` pinned as literals before the split (origin/main 7522a158).
    static let oldRoot: Set<String> = ["blank", "locked", "PI0", "PI1-PI2", "paused", "storeFailed", "JR-1", "PX"]
    static let oldLaunch: Set<String> = ["blank", "PI0", "PI1", "PI2", "paused", "JR-1"]
    static let oldFlow: Set<String> = [
        "splash", "inviteGate", "youreIn", "questions", "privacy", "connect", "gettingReady", "tease", "paywall",
        "firstHome",
    ]
    static let oldDarkFolders = [
        "Features/Shell", "Features/Entries", "Features/Podcasts", "Features/You", "Features/Settings",
        "Features/Goals", "Features/Outside",
    ]

    /// This file's folder: `RetrospectTests/Features/Launcher`.
    static let launcherTests = URL(fileURLWithPath: #filePath).deletingLastPathComponent()

    static func text(of url: URL) throws -> String {
        try String(contentsOf: url, encoding: .utf8)
    }

    @Test("every dark folder is owned by exactly one group, and that group has its own RouteTable file")
    func darkFoldersHaveOneGroupFileEach() {
        let groups = ApprovedRouteGroups.all
        for folder in ApprovedRouteGroups.darkFolders {
            let owners = groups.filter { $0.darkFolders.contains(folder) }
            // `{ $0.name }`, not `\.name`: a key path to a static member on `any ApprovedRouteGroup.Type`
            // crashes SILGen (CI run 41523111313).
            let ownerNames = owners.map { $0.name }
            #expect(owners.count == 1, "\(folder) is owned by \(ownerNames)")
            for owner in owners {
                let file = Self.launcherTests.appendingPathComponent("RouteTable/\(String(describing: owner)).swift")
                #expect(FileManager.default.fileExists(atPath: file.path), "\(owner.name) has no RouteTable/<Group>Routes.swift: \(file.path)")
            }
        }
        let files = groups.map { String(describing: $0) }
        #expect(Set(files).count == files.count, "a group is listed twice in AllGroups.swift")
    }

    @Test("ReleaseRouteTableTests holds no route or folder literal of its own")
    func releaseRouteTableHasNoLiterals() throws {
        let text = try Self.text(of: Self.launcherTests.appendingPathComponent("ReleaseRouteTableTests.swift"))
        // the old declaration form only: `var names: Set<String> = []` inside a helper is fine
        #expect(text.range(of: #"static let \w+: Set<String> = \["#, options: .regularExpression) == nil, "ReleaseRouteTableTests still pins a route set literal")
        for folder in ApprovedRouteGroups.darkFolders {
            #expect(!text.contains("\"\(folder)\""), "ReleaseRouteTableTests still names \(folder)")
        }
    }

    @Test("nothing pinned before the split was lost: the union of the group files covers the old tables")
    func unionCoversOldLiterals() {
        // Wiring only adds routes and empties dark folders, so a wire bite never has to edit this file.
        #expect(Self.oldRoot.isSubset(of: ApprovedRouteGroups.approvedRoot))
        #expect(Self.oldLaunch.isSubset(of: ApprovedRouteGroups.approvedLaunch))
        #expect(Self.oldFlow.isSubset(of: ApprovedRouteGroups.approvedFlow))
        #expect(Set(ApprovedRouteGroups.darkFolders).isSubset(of: Set(Self.oldDarkFolders)))
        // and the suite the fence reads sees the same
        #expect(ReleaseRouteTableTests.approvedRoot == ApprovedRouteGroups.approvedRoot)
        #expect(ReleaseRouteTableTests.approvedLaunch == ApprovedRouteGroups.approvedLaunch)
        #expect(ReleaseRouteTableTests.approvedFlow == ApprovedRouteGroups.approvedFlow)
        #expect(ReleaseRouteTableTests.darkFolders == ApprovedRouteGroups.darkFolders)
    }

    @Test("Diagnostics.swift declares no /v2 route case: the id lists live in DiagnosticsIds.generated.swift")
    func diagnosticsHoldsNoRouteCases() throws {
        let diagnostics = ReleaseRouteTableTests.appRoot.appendingPathComponent("Platform/Diagnostics")
        let main = try Self.text(of: diagnostics.appendingPathComponent("Diagnostics.swift"))
        let routeCase = try NSRegularExpression(pattern: #"^\s*case\s+\w+\s*=\s*"/v2/"#, options: .anchorsMatchLines)
        #expect(routeCase.firstMatch(in: main, range: NSRange(main.startIndex..., in: main)) == nil, "Diagnostics.swift still declares a /v2 route case")
        let generated = try Self.text(of: diagnostics.appendingPathComponent("DiagnosticsIds.generated.swift"))
        #expect(generated.contains("written by P.gen-ids from backend/src/diagnostics/ids.ts; do not edit;"))
        #expect(routeCase.numberOfMatches(in: generated, range: NSRange(generated.startIndex..., in: generated)) == Platform.Diagnostics.Route.allCases.count)
        for name in ["Screen", "Sheet", "Control", "Route"] {
            #expect(generated.contains("enum \(name): String, CaseIterable, Codable, Sendable"), "\(name) is not declared in DiagnosticsIds.generated.swift")
        }
    }

    #if DEBUG
    @Test("the launcher registry lists every group once")
    func registryGroupsAreUnique() {
        let ids = ScreenRegistry.groups.map { ObjectIdentifier($0) }
        #expect(Set(ids).count == ids.count, "a group is registered twice in ScreenRegistry.groups")
    }
    #endif
}
