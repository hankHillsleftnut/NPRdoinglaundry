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
/// `action: "skip"` for that id **and** the id is the test's own display name **and** the test is not T1 (by
/// file, by display name or by id). Written on a T1 test, it traps.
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

    /// What `.knownIssueSkip` does for one id on one test in one file.
    enum Decision: Equatable {
        /// The test runs (no entry, an entry that only tags, or no list at all).
        case run
        /// The list says skip, the test is not T1, the id is the test's display name, and the fix bite is named.
        case skip(fixBite: String)
        /// The file, the test's display name or the id is T1: a skip is refused whatever the list says.
        case refusedT1
        /// The list says skip for the id, but the id is not the display name of the test it decorates: the test
        /// fails, so an alias can never hide which test is being skipped.
        case idMismatch(testName: String)
    }

    struct Missing: Error, CustomStringConvertible {
        let path: String
        var description: String { "KnownIssues: no list at \(path)" }
    }

    struct IdMismatch: Error, CustomStringConvertible {
        let id: String
        let testName: String
        var description: String {
            "knownIssueSkip(\"\(id)\") decorates the test named \"\(testName)\": the id must be the test's display name"
        }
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

    /// The T1 name patterns from the list (each a regular expression, usually `(?i)…`).
    static func namePatterns(in list: List) -> [String] {
        list.t1Areas.compactMap(\.names)
    }

    /// A file is T1 by path when it is under a T1 glob or its path matches a T1 name pattern.
    static func isT1(file: String, in list: List) -> Bool {
        let path = relativePath(file)
        if appGlobs(in: list).contains(where: { matches(glob: $0, path) }) { return true }
        return namePatterns(in: list).contains { path.range(of: $0, options: .regularExpression) != nil }
    }

    /// A test name is T1 when it matches a T1 name pattern.
    static func isT1(name: String, in list: List) -> Bool {
        namePatterns(in: list).contains { name.range(of: $0, options: .regularExpression) != nil }
    }

    /// A test is T1 when its file is under a T1 glob, or its name or file matches a T1 name pattern.
    static func isT1(file: String, name: String, in list: List) -> Bool {
        isT1(file: file, in: list) || isT1(name: name, in: list)
    }

    /// The decision for `.knownIssueSkip(id)` on the test whose display name is `testName`, written in `file`.
    /// Pure, so the trap, the mismatch and the no-op are testable. `testName` is the real `@Test` display name
    /// (the function name when there is none), never the id: T1 is decided on the test, not on what the author
    /// called it.
    static func decision(for id: String, test testName: String, file: String, in list: List?) -> Decision {
        guard let list else { return .run }
        if isT1(file: file, name: testName, in: list) || isT1(name: id, in: list) { return .refusedT1 }
        let path = relativePath(file)
        guard let issue = list.issues.first(where: { $0.test == id && $0.file == path }) else { return .run }
        // a skip lives only while its fix bite is open: once the bite leaves openFixBites the test runs again
        guard issue.action == "skip", issue.tier != "T1", !issue.fixBite.isEmpty, list.openFixBites.contains(issue.fixBite) else { return .run }
        if isT1(file: issue.file, name: issue.test, in: list) { return .refusedT1 }
        guard id == testName else { return .idMismatch(testName: testName) }
        return .skip(fixBite: issue.fixBite)
    }
}

/// The trait behind `.knownIssueSkip`. It reads the decorated test's own display name in `prepare(for:)`, so the
/// T1 check runs on the real test and the id has to be that name.
struct KnownIssueSkipTrait: TestTrait {
    let id: String
    let file: String

    func prepare(for test: Test) async throws {
        let testName = test.displayName ?? test.name
        let decision = KnownIssues.decision(for: id, test: testName, file: file, in: try? KnownIssues.load())
        switch decision {
        case .refusedT1:
            preconditionFailure("knownIssueSkip(\"\(id)\") on the T1 test \"\(testName)\": a T1 test is never silenced (known-issues.json t1Areas)")
        case let .idMismatch(testName):
            throw KnownIssues.IdMismatch(id: id, testName: testName)
        case let .skip(fixBite):
            // the condition trait's own prepare throws the runner's skip, which is not public
            let why = Comment(rawValue: "known issue \(id), fix bite \(fixBite) (known-issues.json)")
            try await ConditionTrait.disabled(if: true, why).prepare(for: test)
        case .run:
            return
        }
    }
}

extension Trait where Self == KnownIssueSkipTrait {
    /// Skips the decorated test only while `known-issues.json` says `action: "skip"` for `id`, `id` is the test's
    /// display name, and the test is not T1; otherwise the test runs as if the trait were not there (an id that is
    /// not the display name fails the test). Traps on a T1 test: T1 is never silenced.
    static func knownIssueSkip(_ id: String, file: String = #filePath) -> Self {
        KnownIssueSkipTrait(id: id, file: file)
    }
}
