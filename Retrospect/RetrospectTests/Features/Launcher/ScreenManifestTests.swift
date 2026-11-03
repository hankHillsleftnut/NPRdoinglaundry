//
//  ScreenManifestTests.swift
//  P.snapshots.a: `scripts/snapshots/screens.json` is the registry, written down. Every registered screen
//  `{ id, group, states[] }` in group order. A normal run holds it equal to `ScreenRegistry`, so a new screen
//  or state is a red test until the manifest is regenerated: the failing test writes the expected file to the
//  simulator's tmp folder (on the Mac's disk) and names the path; copy it over. (`SNAPSHOT_WRITE_MANIFEST=1` in
//  the test's environment writes it in place, but the Platform test plan does not forward `TEST_RUNNER_*`
//  variables, so the tmp copy is the working route.) `folders.json` maps each `Features/<Folder>` to its registry
//  groups: a group with no folder is also red.
//
import Foundation
@testable import Retrospect
import Testing

@MainActor
struct ScreenManifestTests {
    struct Entry: Codable, Equatable {
        let id: String
        let group: String
        let states: [String]
    }

    /// The repo's `scripts/snapshots/` folder, from this file's own path (a local or CI checkout).
    private static var snapshotsDir: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("scripts/snapshots", isDirectory: true)
    }

    /// The registry as the manifest lists it: groups in `ScreenRegistry.groups` order, screens in each group's order.
    private static var fromRegistry: [Entry] {
        ScreenRegistry.groups.flatMap { group in
            group.screens.map { Entry(id: $0.id, group: group.name, states: $0.states) }
        }
    }

    private static func encode(_ entries: [Entry]) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        var data = try encoder.encode(entries)
        data.append(contentsOf: [0x0A])
        return data
    }

    @Test("screens.json equals ScreenRegistry (a failing run writes the expected file to tmp)")
    func manifestEqualsRegistry() throws {
        let file = Self.snapshotsDir.appendingPathComponent("screens.json")
        let registry = Self.fromRegistry
        if ProcessInfo.processInfo.environment["SNAPSHOT_WRITE_MANIFEST"] == "1" {
            try Self.encode(registry).write(to: file, options: .atomic)
            return
        }
        let data = try Data(contentsOf: file)
        let committed = try JSONDecoder().decode([Entry].self, from: data)
        if committed != registry {
            // the expected file, written where the host can read it (a simulator's tmp is on the Mac's disk)
            let copy = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("screens.json")
            try Self.encode(registry).write(to: copy, options: .atomic)
            let how = "copy \(copy.path) to scripts/snapshots/screens.json"
            Issue.record("scripts/snapshots/screens.json is out of date: \(how)")
        }
    }

    @Test("every registry group has a Features folder in folders.json, and no folder names an unknown group")
    func everyGroupHasAFolder() throws {
        let data = try Data(contentsOf: Self.snapshotsDir.appendingPathComponent("folders.json"))
        let folders = try JSONDecoder().decode([String: [String]].self, from: data)
        let covered = Set(folders.values.flatMap { $0 })
        // a loop, not `map(\.name)`: a key path to a static member on `any ScreenGroup.Type` crashes SILGen
        // (RouteTableSplitTests has the same note), and SwiftFormat rewrites `{ $0.name }` into that key path
        var groups = Set<String>()
        for group in ScreenRegistry.groups {
            groups.insert(group.name)
        }
        for group in groups.sorted() {
            #expect(covered.contains(group), "group \"\(group)\" has no Features/<Folder> in scripts/snapshots/folders.json")
        }
        for group in covered.sorted() {
            #expect(groups.contains(group), "folders.json names a group that is not registered: \"\(group)\"")
        }
        for folder in folders.keys {
            #expect(folder.hasPrefix("Features/"), "folders.json keys are Features/<Folder>: \(folder)")
        }
    }
}
