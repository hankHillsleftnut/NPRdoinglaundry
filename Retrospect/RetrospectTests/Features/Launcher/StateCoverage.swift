//
//  StateCoverage.swift
//  P.state-coverage: the five-states rule, shared by `StateCoverageTests` and the `ReleaseRouteTableTests`
//  fence hook. A screen in a lit group (none of its group's folders is in `darkFolders`) must cover the five
//  canonical states, as `scripts/snapshots/states.json` words them (the same file the snapshot matrix reads),
//  or carry an `<owner>: <reason>` in `scripts/snapshots/state-exemptions.json`. The exemptions only shrink.
//
#if DEBUG
import Foundation
@testable import Retrospect

enum StateCoverage {
    struct Screen: Equatable {
        let id: String
        let states: [String]
    }

    struct StateTable: Decodable {
        let canonical: [String: [String]]
        let perScreen: [String: [String: [String]]]

        /// The words that count for `kind` on `screen`: the canonical ones plus the screen's own.
        func words(_ kind: String, screen: String) -> Set<String> {
            Set(canonical[kind] ?? []).union(perScreen[screen]?[kind] ?? [])
        }
    }

    typealias Exemptions = [String: [String: String]]

    static let kinds = ["loading", "content", "empty", "offline", "error"]

    static var snapshotsDir: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("scripts/snapshots", isDirectory: true)
    }

    static func load<T: Decodable>(_ name: String, as _: T.Type) throws -> T {
        try JSONDecoder().decode(T.self, from: Data(contentsOf: snapshotsDir.appendingPathComponent(name)))
    }

    /// Whether a group is lit: none of its folders (folders.json) is dark.
    static func isLit(group: String, folders: [String: [String]], dark: [String]) -> Bool {
        let own = folders.filter { $0.value.contains(group) }.map(\.key)
        return !own.isEmpty && own.allSatisfy { !dark.contains($0) }
    }

    /// The canonical states a screen lacks (names of kinds), before exemptions.
    static func gaps(_ screen: Screen, table: StateTable) -> [String] {
        kinds.filter { table.words($0, screen: screen.id).isDisjoint(with: screen.states) }
    }

    /// Red lines for one group's screens: a gap with no exemption, a malformed exemption, a stale one.
    static func failures(screens: [Screen], table: StateTable, exemptions: Exemptions) -> [String] {
        var out: [String] = []
        for screen in screens {
            let missing = gaps(screen, table: table)
            let exempt = exemptions[screen.id] ?? [:]
            for kind in missing where exempt[kind] == nil {
                out.append("\(screen.id) has no \(kind) state: add one, or an exemption \"<owner>: <reason>\" in scripts/snapshots/state-exemptions.json")
            }
            for (kind, why) in exempt.sorted(by: { $0.key < $1.key }) {
                if !missing.contains(kind) {
                    out.append("\(screen.id) \(kind) exemption is stale (the screen has the state, or \(kind) is not a canonical state): remove it")
                }
                if !hasOwnerAndReason(why) {
                    out.append("\(screen.id) \(kind) exemption \"\(why)\" is not \"<owner>: <reason>\"")
                }
            }
        }
        return out
    }

    static func hasOwnerAndReason(_ text: String) -> Bool {
        let parts = text.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
        return parts.count == 2 && !parts[0].isEmpty && !parts[0].contains(" ") && !parts[1].isEmpty
    }

    /// Exemptions for a screen that is not registered.
    static func unknownScreens(exemptions: Exemptions, registered: Set<String>) -> [String] {
        exemptions.keys.sorted().filter { !registered.contains($0) }
            .map { "exemption for \($0), which is not a registered screen: remove it" }
    }

    /// The rule for one registry group, on the real manifest files. Empty when the group is dark
    /// (reported by `darkGaps`, not failed) or every screen has its states or a valid exemption.
    @MainActor
    static func check(group: any ScreenGroup.Type, dark: [String] = ApprovedRouteGroups.darkFolders) throws -> [String] {
        let folders = try load("folders.json", as: [String: [String]].self)
        guard isLit(group: group.name, folders: folders, dark: dark) else { return [] }
        let table = try load("states.json", as: StateTable.self)
        let exemptions = try load("state-exemptions.json", as: Exemptions.self)
        let screens = group.screens.map { Screen(id: $0.id, states: $0.states) }
        return failures(screens: screens, table: table, exemptions: exemptions)
    }

    /// Dark groups' gaps, for the message only.
    @MainActor
    static func darkGaps(dark: [String] = ApprovedRouteGroups.darkFolders) throws -> [String] {
        let folders = try load("folders.json", as: [String: [String]].self)
        let table = try load("states.json", as: StateTable.self)
        var out: [String] = []
        for group in ScreenRegistry.groups where !isLit(group: group.name, folders: folders, dark: dark) {
            for screen in group.screens {
                let missing = gaps(Screen(id: screen.id, states: screen.states), table: table)
                if !missing.isEmpty { out.append("\(screen.id) (\(group.name)): \(missing.joined(separator: ", "))") }
            }
        }
        return out
    }
}
#endif
