import Foundation
import Testing

/// P.flake acceptance: the known-issue list decodes, a T1 issue is only ever tagged, and nothing under the T1
/// globs is silenced (no known-issue wrapper, no disabled trait, no skip, no `#if false`, no plan exclusion).
/// Every silencer anywhere names its fix bite. Runs in the Platform plan, so CI enforces it.
@Suite(.timeLimit(.minutes(1)))
struct KnownIssuesTests {
    // The banned tokens are assembled so this file never contains them whole (it is scanned too).
    private static let open = "("
    private static let silencers: [String] = [
        "withKnownIssue", ".disabled" + open, "XCTSkip", ".knownIssueSkip" + open, "#if false", "@available(*, unavailable)",
    ]
    private static let knownIssueCall = "withKnownIssue" + open

    private static func swiftFiles(under folder: URL) -> [URL] {
        guard let walk = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil) else { return [] }
        return walk.compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }.sorted { $0.path < $1.path }
    }

    private static func relative(_ url: URL) -> String { KnownIssues.relativePath(url.path) }

    /// The files under the app's T1 globs, found by walking the glob's fixed folder prefix.
    private static func t1Files(in list: KnownIssues.List) -> [URL] {
        var files: [URL] = []
        for glob in KnownIssues.appGlobs(in: list) {
            let fixed = glob.components(separatedBy: "/").prefix { !$0.contains("*") && !$0.contains("?") }
            let folder = fixed.dropFirst().reduce(KnownIssues.root) { $0.appendingPathComponent($1, isDirectory: true) }
            files += swiftFiles(under: folder).filter { KnownIssues.matches(glob: glob, relative($0)) }
        }
        return files
    }

    // MARK: (a) the list decodes

    @Test("(a) the list decodes, with the seed entry and the T1 areas")
    func listDecodes() throws {
        let list = try KnownIssues.load()
        #expect(KnownIssues.appGlobs(in: list).count >= 3)
        #expect(list.t1Areas.contains { $0.names != nil })
        let seed = list.issues.first { $0.fixBite == "FR.b2.struggle" }
        #expect(seed?.file == "RetrospectTests/Features/FirstRun/QuestionsModelTests.swift")
        #expect(seed?.tier == "other")
        #expect(seed?.action == "tag")
        for issue in list.issues {
            #expect(["T1", "other"].contains(issue.tier), "\(issue.test): tier \(issue.tier)")
            #expect(["tag", "skip"].contains(issue.action), "\(issue.test): action \(issue.action)")
            #expect(!issue.fixBite.isEmpty, "\(issue.test) names no fix bite")
        }
    }

    // MARK: (b) T1 is tag only

    @Test("(b) every issue in a T1 area is tier T1 and action tag")
    func t1IssuesOnlyTag() throws {
        let list = try KnownIssues.load()
        for issue in list.issues where (issue.repo ?? "app") == "app" {
            guard KnownIssues.isT1(file: issue.file, name: issue.test, in: list) else { continue }
            #expect(issue.tier == "T1", "\(issue.test) is in a T1 area but tier \(issue.tier)")
            #expect(issue.action == "tag", "\(issue.test) is T1 but action \(issue.action): a T1 test is never silenced")
        }
    }

    // MARK: (c) no silencer in a T1 file

    @Test("(c) no file under a T1 glob contains a silencer")
    func noSilencerInT1Files() throws {
        let list = try KnownIssues.load()
        let files = Self.t1Files(in: list)
        #expect(files.count >= 20, "the T1 globs should find the Store, Session and Backend suites")
        for file in files {
            let text = try String(contentsOf: file, encoding: .utf8)
            for token in Self.silencers {
                #expect(!text.contains(token), "\(Self.relative(file)) contains \(token)")
            }
        }
    }

    // MARK: (d) the plan drops no T1 suite

    @Test("(d) Platform.xctestplan skips or deselects no T1 suite")
    func planKeepsT1Suites() throws {
        let list = try KnownIssues.load()
        let suites = Self.t1Files(in: list).map { $0.deletingPathExtension().lastPathComponent }
        let planURL = KnownIssues.root.deletingLastPathComponent().appendingPathComponent("Platform.xctestplan")
        let plan = try JSONSerialization.jsonObject(with: Data(contentsOf: planURL)) as? [String: Any]
        let targets = plan?["testTargets"] as? [[String: Any]] ?? []
        #expect(!targets.isEmpty)
        for target in targets {
            let skipped = target["skippedTests"] as? [String] ?? []
            for suite in suites {
                #expect(!skipped.contains { $0 == suite || $0.hasPrefix(suite + "/") }, "\(suite) is skipped in the plan")
            }
            if let selected = target["selectedTests"] as? [String] {
                for suite in suites {
                    #expect(selected.contains { $0 == suite || $0.hasPrefix(suite + "/") }, "\(suite) is dropped by selectedTests")
                }
            }
        }
    }

    // MARK: (e) every known-issue wrapper is listed

    @Test("(e) every known-issue wrapper in RetrospectTests has a listed entry with a fix bite")
    func everyWrapperIsListed() throws {
        let list = try KnownIssues.load()
        var found = 0
        for file in Self.swiftFiles(under: KnownIssues.root) {
            let text = try String(contentsOf: file, encoding: .utf8)
            guard text.contains(Self.knownIssueCall) else { continue }
            found += 1
            let path = Self.relative(file)
            let entries = list.issues.filter { $0.file == path && !$0.fixBite.isEmpty }
            #expect(!entries.isEmpty, "\(path) wraps a known issue but has no entry with a fix bite")
            for entry in entries {
                #expect(text.contains(entry.test), "\(path): the listed test name is not in the file")
            }
        }
        #expect(found >= 1, "the struggle wrapper should be found")
    }

    // MARK: (f) a skip never lives forever

    @Test("(f) every skip entry names a fix bite the list marks open")
    func skipsNameOpenFixBites() throws {
        let list = try KnownIssues.load()
        for issue in list.issues where issue.action == "skip" {
            #expect(list.openFixBites.contains(issue.fixBite), "\(issue.test) skips on \(issue.fixBite), which is not open")
        }
    }

    // MARK: the matcher and the trait's decision

    private static let fakeList = KnownIssues.List(
        t1Areas: [
            .init(repo: "app", glob: "RetrospectTests/Platform/Store/**", names: nil),
            .init(repo: "backend", glob: "tests/sessions-*.test.ts", names: nil),
            .init(repo: nil, glob: nil, names: "(?i)outbox|double.?send"),
        ],
        openFixBites: ["X.fix"],
        issues: [
            .init(test: "a slow sample", file: "RetrospectTests/Features/Foo/FooTests.swift", repo: "app", area: "features",
                  tier: "other", action: "skip", fixBite: "X.fix", since: "2026-11-02", evidence: [1, 2]),
            .init(test: "a tagged one", file: "RetrospectTests/Features/Foo/FooTests.swift", repo: "app", area: "features",
                  tier: "other", action: "tag", fixBite: "X.fix", since: "2026-11-02", evidence: []),
            .init(test: "the outbox sends once", file: "RetrospectTests/Features/Foo/FooTests.swift", repo: "app", area: "features",
                  tier: "other", action: "skip", fixBite: "X.fix", since: "2026-11-02", evidence: []),
        ]
    )

    @Test("globs: ** spans folders, * stays in a segment")
    func globs() {
        #expect(KnownIssues.matches(glob: "RetrospectTests/Platform/Store/**", "RetrospectTests/Platform/Store/OutboxTests.swift"))
        #expect(KnownIssues.matches(glob: "RetrospectTests/Platform/Store/**", "RetrospectTests/Platform/Store/Deep/XTests.swift"))
        #expect(!KnownIssues.matches(glob: "RetrospectTests/Platform/Store/**", "RetrospectTests/Platform/Support/StoreTests.swift"))
        #expect(KnownIssues.matches(glob: "tests/sessions-*.test.ts", "tests/sessions-store.test.ts"))
        #expect(!KnownIssues.matches(glob: "tests/sessions-*.test.ts", "tests/sessions-x/y.test.ts"))
        #expect(!KnownIssues.matches(glob: "tests/entries*.test.ts", "tests/entries.test.ts.bak"))
    }

    @Test("T1 by path, by name, and by neither")
    func t1Matcher() {
        let list = Self.fakeList
        #expect(KnownIssues.isT1(file: "/x/Retrospect/RetrospectTests/Platform/Store/OutboxTests.swift", name: "anything", in: list))
        #expect(KnownIssues.isT1(file: "/x/Retrospect/RetrospectTests/Features/Foo/FooTests.swift", name: "a double send", in: list))
        #expect(KnownIssues.isT1(file: "/x/Retrospect/RetrospectTests/Features/Foo/OutboxFlowTests.swift", name: "plain", in: list))
        #expect(!KnownIssues.isT1(file: "/x/Retrospect/RetrospectTests/Features/Foo/FooTests.swift", name: "a slow sample", in: list))
    }

    @Test("the trait: no-op without a list or an entry, skip only for a listed non-T1 test")
    func decisions() {
        let file = "/x/Retrospect/RetrospectTests/Features/Foo/FooTests.swift"
        #expect(KnownIssues.decision(for: "a slow sample", file: file, in: nil) == .run)
        #expect(KnownIssues.decision(for: "not listed", file: file, in: Self.fakeList) == .run)
        #expect(KnownIssues.decision(for: "a tagged one", file: file, in: Self.fakeList) == .run)
        #expect(KnownIssues.decision(for: "a slow sample", file: file, in: Self.fakeList) == .skip(fixBite: "X.fix"))
        // the same id in another file is not the listed one
        #expect(KnownIssues.decision(for: "a slow sample", file: "/x/Retrospect/RetrospectTests/Features/Bar/BarTests.swift", in: Self.fakeList) == .run)
    }

    @Test("the trait refuses T1 whatever the list says: a T1 file, or a T1 name listed as skippable")
    func refusesT1() {
        let t1File = "/x/Retrospect/RetrospectTests/Platform/Store/OutboxTests.swift"
        #expect(KnownIssues.decision(for: "anything", file: t1File, in: Self.fakeList) == .refusedT1)
        #expect(KnownIssues.decision(for: "anything", file: t1File, in: nil) == .run, "without a list there is nothing to skip, so nothing to refuse")
        let fooFile = "/x/Retrospect/RetrospectTests/Features/Foo/FooTests.swift"
        #expect(KnownIssues.decision(for: "the outbox sends once", file: fooFile, in: Self.fakeList) == .refusedT1)
    }

    @Test("the seed entry runs its test: a tag changes nothing at run time")
    func seedRuns() throws {
        let list = try KnownIssues.load()
        let file = KnownIssues.root.appendingPathComponent("Features/FirstRun/QuestionsModelTests.swift").path
        let id = "every core key is one the answers door knows (struggle is pending the attach phase)"
        #expect(KnownIssues.decision(for: id, file: file, in: list) == .run)
    }
}
