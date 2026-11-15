import Foundation
import Testing

/// P.flake acceptance: the known-issue list decodes, a T1 issue is only ever tagged, and no T1 test (by glob or
/// by name, wherever it lives) is silenced. The scan is structural, not a token list: every T1 `@Test` and every
/// `@Suite` in a file holding one may carry only the allowed traits (`.tags`, `.timeLimit`, `.serialized`, and an
/// `.enabled(if:)` on one of the two named environment gates); every T1 test body, and the whole of a T1-glob file,
/// is refused any known silencer in any syntax (`withKnownIssue` with or without arguments, a condition trait,
/// `XCTSkip`, `XCTExpectFailure`, `#if false` or a non-iOS `#if`, `@available(*, unavailable)`, a body that is
/// only `return`); and the plan drops no T1 suite. Every silencer anywhere names its fix bite. Runs in the
/// Platform plan, so CI enforces it.
@Suite(.timeLimit(.minutes(1)))
struct KnownIssuesTests {
    typealias Scan = KnownIssuesScan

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

    /// A file under RetrospectTests that holds at least one T1 test, with those tests.
    struct T1File {
        var file: URL
        var text: String
        var tests: [Scan.ParsedTest]
    }

    private static func t1TestFiles(in list: KnownIssues.List) throws -> [T1File] {
        try swiftFiles(under: KnownIssues.root).compactMap { file in
            let text = try String(contentsOf: file, encoding: .utf8)
            let all = Scan.tests(in: text)
            let t1 = KnownIssues.isT1(file: file.path, in: list) ? all : all.filter { KnownIssues.isT1(name: $0.name, in: list) }
            return t1.isEmpty ? nil : T1File(file: file, text: text, tests: t1)
        }
    }

    // MARK: (a) the list decodes

    @Test("(a) the list decodes, with the T1 areas")
    func listDecodes() throws {
        let list = try KnownIssues.load()
        #expect(KnownIssues.appGlobs(in: list).count >= 3)
        #expect(list.t1Areas.contains { $0.names != nil })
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

    // MARK: (c) no silencer in a T1 file, nor on a T1 test anywhere

    @Test("(c) no file under a T1 glob silences anything, in any form, outside its allowed traits")
    func noSilencerInT1Files() throws {
        let list = try KnownIssues.load()
        let files = Self.t1Files(in: list)
        #expect(files.count >= 20, "the T1 globs should find the Store, Session and Backend suites")
        for file in files {
            let text = try String(contentsOf: file, encoding: .utf8)
            #expect(KnownIssues.isT1(file: file.path, in: list))
            for violation in Scan.violations(path: Self.relative(file), text: text, list: list) {
                #expect(Bool(false), "\(violation)")
            }
        }
    }

    @Test("(c) no T1 test anywhere, by glob or by name, is silenced: only allowed traits, no wrapper, no skip, no dead code")
    func noSilencerOnT1TestsAnywhere() throws {
        let list = try KnownIssues.load()
        let files = try Self.t1TestFiles(in: list)
        #expect(files.count >= 25, "T1 tests live under the globs and, by name, in the feature suites")
        let byName = "RetrospectTests/Platform/AppEnvironmentTests.swift"
        #expect(files.contains { Self.relative($0.file) == byName }, "AppEnvironmentTests has tests that are T1 by name")
        for entry in files {
            for violation in Scan.violations(path: Self.relative(entry.file), text: entry.text, list: list) {
                #expect(Bool(false), "\(violation)")
            }
        }
    }

    @Test("(c) the environment gates are the only .enabled(if:) a T1 test carries, and each is a computed probe")
    func environmentGatesAreProbes() throws {
        let list = try KnownIssues.load()
        var gated = 0
        for entry in try Self.t1TestFiles(in: list) {
            for test in entry.tests where test.attribute.contains(".enabled" + Scan.open) {
                gated += 1
                let attr = String(test.attribute.dropFirst("@Test".count))
                let args = Scan.topLevelArguments(ofAttribute: attr).filter { $0.hasPrefix(".enabled" + Scan.open) }
                for arg in args {
                    #expect(Scan.environmentGate(in: arg) != nil, "\(Self.relative(entry.file)): \"\(test.name)\" is gated on \(arg)")
                }
            }
        }
        #expect(gated >= 2, "SystemKeychainTests and LocalDatabaseTests gate on the test host's capabilities")
    }

    // MARK: (d) the plan drops no T1 suite

    @Test("(d) Platform.xctestplan enables every target and skips or deselects no T1 suite")
    func planKeepsT1Suites() throws {
        let list = try KnownIssues.load()
        var suites: [String] = []
        for entry in try Self.t1TestFiles(in: list) {
            suites += Scan.typeNames(in: entry.text)
        }
        #expect(suites.contains("CreateEntryEndpointTests"), "suite names are read from the declarations, not from file names")
        #expect(suites.contains("NonceTests"))
        let planURL = KnownIssues.root.deletingLastPathComponent().appendingPathComponent("Platform.xctestplan")
        let plan = try JSONSerialization.jsonObject(with: Data(contentsOf: planURL)) as? [String: Any]
        let targets = plan?["testTargets"] as? [[String: Any]] ?? []
        #expect(!targets.isEmpty)
        let unitTargets = targets.filter { ($0["target"] as? [String: Any])?["name"] as? String == "RetrospectTests" }
        #expect(unitTargets.count == 1, "the plan must include exactly one RetrospectTests target")
        func names(_ suite: String, _ id: String) -> Bool {
            id == suite || id.hasPrefix(suite + "/") || id.hasSuffix("/" + suite) || id.contains("/" + suite + "/")
        }
        for target in targets {
            #expect(target["enabled"] as? Bool != false, "a test target is disabled in the plan")
            // These suites come from RetrospectTests; another target's filters cannot select or skip them.
            guard (target["target"] as? [String: Any])?["name"] as? String == "RetrospectTests" else { continue }
            let skipped = target["skippedTests"] as? [String] ?? []
            for suite in suites {
                #expect(!skipped.contains { names(suite, $0) }, "\(suite) is skipped in the plan")
            }
            if let selected = target["selectedTests"] as? [String] {
                for suite in suites {
                    #expect(selected.contains { names(suite, $0) }, "\(suite) is dropped by selectedTests")
                }
            }
        }
    }

    // MARK: (e) every known-issue wrapper is listed, and never on a T1 test

    @Test("(e) every known-issue wrapper in RetrospectTests, in any form, has a listed non-T1 entry with a fix bite")
    func everyWrapperIsListed() throws {
        let list = try KnownIssues.load()
        var found = 0
        for file in Self.swiftFiles(under: KnownIssues.root) {
            let text = try String(contentsOf: file, encoding: .utf8)
            guard Scan.matches(Scan.knownIssuePattern, text) else { continue }
            found += 1
            let path = Self.relative(file)
            let entries = list.issues.filter { $0.file == path && !$0.fixBite.isEmpty }
            #expect(!entries.isEmpty, "\(path) wraps a known issue but has no entry with a fix bite")
            for entry in entries {
                #expect(text.contains(entry.test), "\(path): the listed test name is not in the file")
                #expect(!KnownIssues.isT1(file: path, name: entry.test, in: list), "\(path): \(entry.test) is T1; a known-issue wrapper would hide its failure")
            }
            for test in Scan.tests(in: text) where Scan.matches(Scan.knownIssuePattern, test.body) {
                #expect(!KnownIssues.isT1(file: path, name: test.name, in: list), "\(path): \"\(test.name)\" is T1 and wraps a known issue")
            }
        }
        #expect(found >= 0)
    }

    // MARK: (f) a skip never lives forever, and names the real test

    @Test("(f) every skip entry names a fix bite the list marks open, the real @Test display name, and a trait with that id")
    func skipsNameOpenFixBites() throws {
        let list = try KnownIssues.load()
        for issue in list.issues where issue.action == "skip" {
            #expect(list.openFixBites.contains(issue.fixBite), "\(issue.test) skips on \(issue.fixBite), which is not open")
            guard (issue.repo ?? "app") == "app" else { continue }
            let url = KnownIssues.root.deletingLastPathComponent().appendingPathComponent(issue.file)
            let text = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
            let test = Scan.tests(in: text).first { $0.name == issue.test }
            #expect(test != nil, "\(issue.file): no @Test named \(issue.test), so the skip id is not the real test name")
            #expect(
                test?.attribute.contains(".knownIssueSkip" + Scan.open + "\"\(issue.test)\")") == true,
                "\(issue.file): the skip trait on \(issue.test) does not use the listed id"
            )
        }
    }

    // MARK: the parser

    /// assembled, so the wrapper call never appears whole in this file (it is scanned by (e) too)
    private static let sample = """
    @Suite(.timeLimit(.minutes(1)))
    struct SampleTests {
        @Test("live(launch:) keeps its options", .tags(.x))
        func options() {
            \(Scan.knownIssueCall)"x") { }
        }

        @Test func plain() throws {}

        @Test("a (parenthesised) plain name")
        func parenthesised() {}
    }

    private final class Helper {}
    enum Nested { struct Inner {} }
    """

    @Test("the parser reads display names through parentheses, falls back to the function name, and keeps bodies apart")
    func parser() {
        let tests = Scan.tests(in: Self.sample)
        #expect(tests.map { $0.name } == ["live(launch:) keeps its options", "plain()", "a (parenthesised) plain name"])
        #expect(tests[0].attribute == "@Test(\"live(launch:) keeps its options\", .tags(.x))")
        #expect(tests[0].body.contains(Scan.knownIssueCall))
        #expect(!tests[1].body.contains(Scan.knownIssueCall))
        #expect(tests[1].attribute == "@Test")
        #expect(Scan.suiteAttributes(in: Self.sample) == ["(.timeLimit(.minutes(1)))"])
        #expect(Scan.typeNames(in: Self.sample) == ["SampleTests", "Helper", "Nested"])
        let attributed = "@MainActor struct A {}\n@Suite(.serialized) final class B {}\nnonisolated struct C {}\n@Suite(\"x (y)\") @MainActor struct D {}"
        #expect(Scan.typeNames(in: attributed) == ["A", "B", "C", "D"])
        #expect(Scan.topLevelArguments(ofAttribute: "(\"a, (b)\", .tags(.x, .y), arguments: [1, 2])") == ["\"a, (b)\"", ".tags(.x, .y)", "arguments: [1, 2]"])
        #expect(Scan.functionStatements(in: tests[1].body) == "")
        #expect(Scan.functionStatements(in: "func x() {\n    // only a comment\n    return\n}") == "return")
        #expect(!Scan.withoutAttributes(Self.sample).contains(".tags(.x)"))
        #expect(Scan.withoutAttributes(Self.sample).contains(Scan.knownIssueCall))
    }

    // MARK: every silencer form, on an in-memory T1 test, is a violation; a clean one is not

    // assembled, so this file never declares a T1-named test itself (it is scanned by (c) too)
    private static let t1Name = "the sess" + "ion ends cleanly"
    private static let t1Name2 = "an out" + "box send"

    /// A T1-named test (`session`) in a non-T1 file, with `attribute` as its traits and `body` as its statements.
    private static func byName(attribute: String = "", body: String = "#expect(1 == 1)", around: String = "") -> [String] {
        let text = """
        import Testing
        @Suite(.timeLimit(.minutes(1)))
        struct FooTests {
            @Test("an unrelated one")
            func unrelated() { #expect(true) }

            \(around)
            @Test("\(t1Name)"\(attribute))
            func sessionEnds() async throws {
                \(body)
            }
        }
        """
        return Scan.violations(path: "RetrospectTests/Features/Foo/FooTests.swift", text: text, list: fakeList)
    }

    @Test("a clean T1 test with the allowed traits is not a violation; the unrelated test is never scanned")
    func cleanIsClean() {
        #expect(Self.byName() == [])
        #expect(Self.byName(attribute: ", .tags(.x), .timeLimit(.minutes(2))") == [])
        #expect(Self.byName(attribute: ", arguments: [1, 2]", body: "#expect(true)") == [])
        #expect(Self.byName(attribute: ", arguments: [3, 1].sorted()", body: "#expect(true)") == [])
        #expect(Self.byName(around: "#if DEBUG\n#endif") == [])
        #expect(Self.byName(around: "#if os(iOS) && canImport(UIKit)\n#endif") == [])
        // the environment gate, declared as a probe, is allowed; the same gate as a stored value is not
        let probe = "static var isKeychainAvailable: Bool { true }"
        #expect(Self.byName(attribute: ", .enabled(if: isKeychainAvailable, \"unsigned host\")", around: probe) == [])
        #expect(Self.byName(attribute: ", .enabled(if: isKeychainAvailable, \"unsigned host\")", around: "static let isKeychainAvailable = false").count == 1)
    }

    // assembled: the wrapper's name never appears whole in this file
    private static let wrapperName = "withKnown" + "Issue"
    static let wrapperSamples: [String] = [
        wrapperName + "(\"x\") { #expect(false) }", wrapperName + " { #expect(false) }",
        wrapperName + "(isIntermittent: true) {\n #expect(false) }", wrapperName + "\n{ #expect(false) }",
    ]

    @Test(
        "every known-issue wrapper form on a T1 test is a violation: with arguments, bare, trailing closure only",
        arguments: wrapperSamples
    )
    func wrapperForms(body: String) {
        let found = Self.byName(body: body)
        #expect(found.count == 1 && found[0].contains("known-issue wrapper"), "\(found)")
    }

    @Test(
        "every refused trait on a T1 test is a violation: condition traits, bug, the skip trait, a custom trait",
        arguments: [
            ".enabled(if: false)",
            ".enabled(if: false, \"flaky\")",
            ".enabled(if: isKeychainAvailable && false, \"x\")",
            ".disabled(\"flaky\")",
            ".disabled(if: true)",
            ".disabled",
            ".bug(\"https://x\", \"flaky\")",
            ".knownIssueSkip(\"" + t1Name + "\")",
            "ConditionTrait.disabled(if: true)",
            ".enabled { false }",
            ".myTrait",
            "arguments: []",
            "arguments: [:]",
            "arguments: [String]()",
            "arguments: Array<Int>()",
            "arguments: .init()"
        ]
    )
    func refusedTraits(trait: String) {
        let found = Self.byName(attribute: ", " + trait)
        #expect(found.count >= 1, "\(trait) should be refused")
        #expect(found.allSatisfy { $0.contains(Self.t1Name) }, "\(found)")
    }

    @Test("an attribute written in a comment or a string is not one: it neither cuts a T1 body short nor is judged")
    func attributesInCommentsAndStrings() {
        // a mention inside the T1 test's body does not end the body, so the wrapper after it is still caught
        let mentions = ["// see the @Test above", "/* @Test */", "let s = \"@Test\"", "let s = #\"@Test\"#", "let s = \"\"\"\n@Test\n\"\"\""]
        for mention in mentions {
            let found = Self.byName(body: mention + "\n" + Self.wrapperSamples[0])
            #expect(found.count == 1 && found[0].contains("known-issue wrapper"), "\(mention): \(found)")
        }
        // a commented-out test or suite is not judged; a display name that mentions the attribute stays whole
        #expect(Self.byName(around: "// @Test(\"\(Self.t1Name)\", .disabled(\"x\")) func old() {}") == [])
        #expect(Scan.tests(in: "// @Test(\"old\") func old() {}\n@Test(\"q: the @Test name\") func q() {}").map(\.name) == ["q: the @Test name"])
        #expect(Scan.suiteAttributes(in: "// @Suite(.disabled(\"x\"))\n@Suite(.serialized) struct S {}") == ["(.serialized)"])
    }

    @Test("a module-qualified attribute is judged like a bare one: a T1 test or suite under @Testing. is still scanned")
    func qualifiedAttributes() {
        // assembled, so this file never holds a qualified attribute itself
        let test = "@Testing" + ".Test(\"\(Self.t1Name2)\", .disabled(\"x\"))\n    func a() { #expect(true) }"
        let found = Scan.violations(path: "RetrospectTests/Features/Foo/FooTests.swift", text: "struct S {\n    \(test)\n}", list: Self.fakeList)
        #expect(found.count == 1 && found[0].contains(Self.t1Name2), "\(found)")
        let suite = "@Testing" + ".Suite(.disabled(\"x\"))\nstruct S {\n    @Test(\"\(Self.t1Name2)\")\n    func a() { #expect(true) }\n}"
        let inSuite = Scan.violations(path: "RetrospectTests/Features/Foo/FooTests.swift", text: suite, list: Self.fakeList)
        #expect(inSuite.count == 1 && inSuite[0].contains("a suite holding a T1 test"), "\(inSuite)")
        #expect(Scan.tests(in: "@Testing" + ".Test(\"q\") func q() {}").map(\.name) == ["q"])
    }

    @Test("a refused trait on a suite holding a T1 test is a violation", arguments: [".disabled(\"x\")", ".enabled(if: false)", ".bug(\"x\")"])
    func refusedSuiteTraits(trait: String) {
        let text = "@Suite(\(trait))\nstruct S {\n    @Test(\"\(Self.t1Name2)\")\n    func a() { #expect(true) }\n}"
        let found = Scan.violations(path: "RetrospectTests/Features/Foo/FooTests.swift", text: text, list: Self.fakeList)
        #expect(found.count == 1 && found[0].contains("a suite holding a T1 test"), "\(found)")
    }

    @Test(
        "every body silencer on a T1 test is a violation: XCTSkip, XCTExpectFailure, a condition trait built by hand, an empty or return-only body",
        arguments: [
            "throw XCT" + "Skip(\"flaky\")",
            "XCT" + "ExpectFailure(\"flaky\") { #expect(false) }",
            "_ = Condition" + "Trait.disabled(if: true)",
            "return",
            "",
            "// nothing\n return // later"
        ]
    )
    func bodySilencerForms(body: String) {
        let found = Self.byName(body: body)
        #expect(found.count >= 1 && found.allSatisfy { $0.contains(Self.t1Name) }, "\(body): \(found)")
    }

    @Test(
        "every compile-out form around a T1 test is a violation: #if false, a non-iOS platform, a negation, @available unavailable",
        arguments: [
            "#if false",
            "#if os(macOS)",
            "#if os(watchOS) || os(tvOS)",
            "#if !os(iOS)",
            "#if !targetEnvironment(simulator)",
            "#if DEBUG && !RELEASE",
            "@available(*, unavailable)",
            "@available(iOS, obsoleted: 1.0)"
        ]
    )
    func compileOutForms(around: String) {
        let found = Self.byName(around: around + (around.hasPrefix("#if") ? "\n#endif" : ""))
        #expect(found.count == 1, "\(around): \(found)")
    }

    @Test("in a T1-glob file, a silencer anywhere outside the attributes is a violation, even outside a test")
    func wholeFileScan() {
        let text = "struct S {\n    static func helper() { \(Scan.knownIssueCall)\"x\") {} }\n    @Test(\"plain\") func a() { #expect(true) }\n}"
        let found = Scan.violations(path: "RetrospectTests/Platform/Store/OutboxTests.swift", text: text, list: Self.fakeList)
        #expect(found.count == 1 && found[0].contains("a T1 file"), "\(found)")
        let clean = "struct S {\n    @Test(\"plain\", .timeLimit(.minutes(1))) func a() { #expect(true) }\n}"
        #expect(Scan.violations(path: "RetrospectTests/Platform/Store/OutboxTests.swift", text: clean, list: Self.fakeList) == [])
    }

    // MARK: the matcher and the trait's decision

    private static let fakeList = KnownIssues.List(
        t1Areas: [
            .init(repo: "app", glob: "RetrospectTests/Platform/Store/**", names: nil),
            .init(repo: "backend", glob: "tests/sessions-*.test.ts", names: nil),
            .init(repo: nil, glob: nil, names: "(?i)outbox|double.?send|session"),
        ],
        openFixBites: ["X.fix"],
        issues: [
            .init(
                test: "a slow sample",
                file: "RetrospectTests/Features/Foo/FooTests.swift",
                repo: "app",
                area: "features",
                tier: "other",
                action: "skip",
                fixBite: "X.fix",
                since: "2026-11-02",
                evidence: [1, 2]
            ),
            .init(
                test: "a tagged one",
                file: "RetrospectTests/Features/Foo/FooTests.swift",
                repo: "app",
                area: "features",
                tier: "other",
                action: "tag",
                fixBite: "X.fix",
                since: "2026-11-02",
                evidence: []
            ),
            .init(
                test: "the outbox sends once",
                file: "RetrospectTests/Features/Foo/FooTests.swift",
                repo: "app",
                area: "features",
                tier: "other",
                action: "skip",
                fixBite: "X.fix",
                since: "2026-11-02",
                evidence: []
            ),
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

    @Test("the trait: no-op without a list or an entry, skip only for a listed non-T1 test whose id is its display name")
    func decisions() {
        let file = "/x/Retrospect/RetrospectTests/Features/Foo/FooTests.swift"
        #expect(KnownIssues.decision(for: "a slow sample", test: "a slow sample", file: file, in: nil) == .run)
        #expect(KnownIssues.decision(for: "not listed", test: "not listed", file: file, in: Self.fakeList) == .run)
        #expect(KnownIssues.decision(for: "a tagged one", test: "a tagged one", file: file, in: Self.fakeList) == .run)
        #expect(KnownIssues.decision(for: "a slow sample", test: "a slow sample", file: file, in: Self.fakeList) == .skip(fixBite: "X.fix"))
        var closed = Self.fakeList
        closed.openFixBites = []
        #expect(KnownIssues.decision(for: "a slow sample", test: "a slow sample", file: file, in: closed) == .run, "a skip whose fix bite closed runs the test")
        // the same id in another file is not the listed one
        let barFile = "/x/Retrospect/RetrospectTests/Features/Bar/BarTests.swift"
        #expect(KnownIssues.decision(for: "a slow sample", test: "a slow sample", file: barFile, in: Self.fakeList) == .run)
        // a listed id on a test with another name never skips: the test fails instead
        #expect(KnownIssues.decision(for: "a slow sample", test: "a quick one", file: file, in: Self.fakeList)
            == .idMismatch(testName: "a quick one"))
    }

    @Test("the trait refuses T1 whatever the list says: a T1 file, a T1 display name under an innocent id, or a T1 id")
    func refusesT1() {
        let t1File = "/x/Retrospect/RetrospectTests/Platform/Store/OutboxTests.swift"
        #expect(KnownIssues.decision(for: "anything", test: "anything", file: t1File, in: Self.fakeList) == .refusedT1)
        #expect(
            KnownIssues.decision(for: "anything", test: "anything", file: t1File, in: nil) == .run,
            "without a list there is nothing to skip, so nothing to refuse"
        )
        let fooFile = "/x/Retrospect/RetrospectTests/Features/Foo/FooTests.swift"
        #expect(KnownIssues.decision(for: "the outbox sends once", test: "the outbox sends once", file: fooFile, in: Self.fakeList) == .refusedT1)
        // the checker's path: a T1-by-name test skipped under a listed, innocent id
        #expect(KnownIssues.decision(for: "a slow sample", test: "the outbox sends once", file: fooFile, in: Self.fakeList) == .refusedT1)
        #expect(KnownIssues.decision(for: "a double send", test: "a slow sample", file: fooFile, in: Self.fakeList) == .refusedT1)
    }

    @Test("the seed entry runs its test: a tag changes nothing at run time")
    func seedRuns() throws {
        let list = try KnownIssues.load()
        let file = KnownIssues.root.appendingPathComponent("Features/FirstRun/QuestionsModelTests.swift").path
        let id = "every core key is one the answers door knows (struggle is pending the attach phase)"
        #expect(KnownIssues.decision(for: id, test: id, file: file, in: list) == .run)
    }
}
