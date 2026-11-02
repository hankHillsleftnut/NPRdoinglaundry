import Foundation
import Testing

/// P.flake: the known-issue list `RetrospectTests/known-issues.json`, read from the repo by `#filePath`
/// (as `Fixtures` does), never from the bundle.
///
/// One rule: a T1 test (store, session, backend, outbox, double-send…) is never silenced. `t1Areas` in the
/// list is the single definition of T1, shared with `backend/tests/known-issues.test.ts` and
/// `pipeline/tools/flake.py`. A T1 issue is only ever `tag`ged: the test keeps running and a failure stays red.
///
/// `.knownIssueSkip("<test id>")` is the only skip mechanism, and it is a no-op unless the list says
/// `action: "skip"` for that id **and** the id is not T1. Written in a T1 file, it traps.
enum KnownIssues {
    struct Area: Decodable, Equatable {
        var repo: String?
        var glob: String?
        var names: String?
    }

    struct Issue: Decodable, Equatable {
        var test: String
        var file: String
        var repo: String?
        var area: String
        var tier: String
        var action: String
        var fixBite: String
        var since: String
        var evidence: [Int]
    }

    struct List: Decodable, Equatable {
        var t1Areas: [Area]
        var openFixBites: [String]
        var issues: [Issue]
    }

    /// What `.knownIssueSkip` does for one id in one file.
    enum Decision: Equatable {
        /// The test runs (no entry, an entry that only tags, or no list at all).
        case run
        /// The list says skip, the test is not T1, and the fix bite is named.
        case skip(fixBite: String)
        /// The file or the name is T1: a skip is refused whatever the list says.
        case refusedT1
    }

    struct Missing: Error, CustomStringConvertible {
        let path: String
        var description: String { "KnownIssues: no list at \(path)" }
    }

    /// The repo's `Retrospect/RetrospectTests`, found from this file's place in the repo.
    static let root: URL = .init(fileURLWithPath: #filePath)
        .deletingLastPathComponent() // Support
        .deletingLastPathComponent() // Platform
        .deletingLastPathComponent() // RetrospectTests

    static let listURL: URL = root.appendingPathComponent("known-issues.json")

    static func load(from url: URL = listURL) throws -> List {
        guard FileManager.default.fileExists(atPath: url.path) else { throw Missing(path: url.path) }
        return try JSONDecoder().decode(List.self, from: Data(contentsOf: url))
    }

    /// `RetrospectTests/...` from an absolute `#filePath`; the path unchanged when it is not under the tests folder.
    static func relativePath(_ filePath: String) -> String {
        guard let range = filePath.range(of: "RetrospectTests/") else { return filePath }
        return String(filePath[range.lowerBound...])
    }

    /// Glob match on a repo-relative path: `**` spans folders, `*` and `?` stay inside one segment.
    static func matches(glob: String, _ path: String) -> Bool {
        var pattern = "^"
        var rest = Substring(glob)
        while let char = rest.first {
            if rest.hasPrefix("**") {
                pattern += ".*"
                rest = rest.dropFirst(2)
            } else if char == "*" {
                pattern += "[^/]*"
                rest = rest.dropFirst()
            } else if char == "?" {
                pattern += "[^/]"
                rest = rest.dropFirst()
            } else {
                pattern += NSRegularExpression.escapedPattern(for: String(char))
                rest = rest.dropFirst()
            }
        }
        pattern += "$"
        return path.range(of: pattern, options: .regularExpression) != nil
    }

    /// The app's T1 path globs from the list.
    static func appGlobs(in list: List) -> [String] {
        list.t1Areas.compactMap { ($0.repo ?? "app") == "app" ? $0.glob : nil }
    }

    /// A test is T1 when its file is under a T1 glob, or its name or file matches a T1 name pattern.
    static func isT1(file: String, name: String, in list: List) -> Bool {
        let path = relativePath(file)
        if appGlobs(in: list).contains(where: { matches(glob: $0, path) }) { return true }
        for pattern in list.t1Areas.compactMap(\.names) {
            if name.range(of: pattern, options: .regularExpression) != nil { return true }
            if path.range(of: pattern, options: .regularExpression) != nil { return true }
        }
        return false
    }

    /// The decision for `.knownIssueSkip(id)` written in `file`. Pure, so the trap and the no-op are testable.
    static func decision(for id: String, file: String, in list: List?) -> Decision {
        guard let list else { return .run }
        if isT1(file: file, name: id, in: list) { return .refusedT1 }
        let path = relativePath(file)
        guard let issue = list.issues.first(where: { $0.test == id && $0.file == path }) else { return .run }
        guard issue.action == "skip", issue.tier != "T1", !issue.fixBite.isEmpty else { return .run }
        if isT1(file: issue.file, name: issue.test, in: list) { return .refusedT1 }
        return .skip(fixBite: issue.fixBite)
    }
}

extension Trait where Self == ConditionTrait {
    /// Skips `id` only while `known-issues.json` says `action: "skip"` for it and it is not T1; otherwise the
    /// test runs as if the trait were not there. Traps when written in a T1 file: T1 is never silenced.
    static func knownIssueSkip(_ id: String, file: String = #filePath) -> Self {
        let decision = KnownIssues.decision(for: id, file: file, in: try? KnownIssues.load())
        switch decision {
        case .refusedT1:
            preconditionFailure("knownIssueSkip(\"\(id)\") in a T1 test file: a T1 test is never silenced (known-issues.json t1Areas)")
        case let .skip(fixBite):
            return .disabled(if: true, "known issue \(id), fix bite \(fixBite) (known-issues.json)")
        case .run:
            return .disabled(if: false)
        }
    }
}
