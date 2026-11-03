import Foundation
import Testing

/// P.flake acceptance: the known-issue list decodes, a T1 issue is only ever tagged, and no T1 test (by glob or
/// by name, wherever it lives) is silenced: no known-issue wrapper, no disabled trait, no skip, no `#if false`,
/// no plan exclusion. Every silencer anywhere names its fix bite. Runs in the Platform plan, so CI enforces it.
@Suite(.timeLimit(.minutes(1)))
struct KnownIssuesTests {
    // The banned tokens are assembled so this file never contains them whole (it is scanned too).
    private static let open = "("
    private static let knownIssueCall = "withKnownIssue" + open
    /// Traits that stop a test or a suite from running at all.
    private static let traitSilencers: [String] = [".disabled" + open, ".knownIssueSkip" + open]
    /// Tokens that take a whole test or file out of the run, checked over any file that holds a T1 test.
    private static let fileSilencers: [String] = ["XCT" + "Skip", "#if " + "false", "@available" + open + "*, unavailable)"]
    private static let silencers: [String] = [knownIssueCall] + traitSilencers + fileSilencers
    private static let testAttribute = "@Test"
    private static let suiteAttribute = "@Suite"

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

    // MARK: reading tests out of a source file

    /// One `@Test` in a source file: its display name (the function name when it has none), the text of the
    /// attribute (`@Test(...)`), and everything after it up to the next `@Test` (the function and its body).
    struct ParsedTest: Equatable {
        var name: String
        var attribute: String
        var body: String
    }

    /// The content of the attribute starting at `start` (`@Test` or `@Suite`): the text up to its matching `)`,
    /// with string literals (which may hold parentheses) kept whole. `@Test func …` with no parentheses yields "".
    static func attributeText(in text: String, from start: String.Index) -> (content: String, end: String.Index) {
        var i = start
        while i < text.endIndex, text[i].isLetter || text[i] == "@" { i = text.index(after: i) }
        guard i < text.endIndex, text[i] == "(" else { return ("", i) }
        var depth = 0
        var inString = false
        var j = i
        while j < text.endIndex {
            let c = text[j]
            if inString {
                if c == "\\" { j = text.index(after: j) } else if c == "\"" { inString = false }
            } else if c == "\"" {
                inString = true
            } else if c == "(" {
                depth += 1
            } else if c == ")" {
                depth -= 1
                if depth == 0 { return (String(text[i ... j]), text.index(after: j)) }
            }
            j = text.index(after: j)
        }
        return (String(text[i...]), text.endIndex)
    }

    /// The first string literal of an attribute's content, when the content starts with one: the display name.
    static func displayName(inAttribute content: String) -> String? {
        var s = Substring(content.dropFirst()).drop { $0 == " " || $0 == "\n" }
        guard s.first == "\"" else { return nil }
        s = s.dropFirst()
        var out = ""
        while let c = s.first {
            if c == "\\" {
                s = s.dropFirst()
                if let e = s.first { out.append(e); s = s.dropFirst() }
            } else if c == "\"" {
                return out
            } else {
                out.append(c)
                s = s.dropFirst()
            }
        }
        return out
    }

    /// The name of the function declared after an attribute, for tests with no display name.
    static func functionName(after text: Substring) -> String {
        guard let range = text.range(of: "func ") else { return "" }
        let rest = text[range.upperBound...]
        return String(rest.prefix { $0.isLetter || $0.isNumber || $0 == "_" }) + "()"
    }

    /// Every `@Test` in `text`, in order. Each test's `body` reaches to the next `@Test`.
    static func tests(in text: String) -> [ParsedTest] {
        var starts: [String.Index] = []
        var search = text.startIndex
        while let r = text.range(of: testAttribute, range: search ..< text.endIndex) {
            let after = r.upperBound
            if after == text.endIndex || !(text[after].isLetter || text[after].isNumber) { starts.append(r.lowerBound) }
            search = after
        }
        return starts.enumerated().map { n, start in
            let attr = attributeText(in: text, from: start)
            let bodyEnd = n + 1 < starts.count ? starts[n + 1] : text.endIndex
            let body = text[min(attr.end, bodyEnd) ..< bodyEnd]
            let name = displayName(inAttribute: attr.content) ?? functionName(after: body)
            return ParsedTest(name: name, attribute: testAttribute + attr.content, body: String(body))
        }
    }

    /// The content of every `@Suite(...)` attribute in `text`.
    static func suiteAttributes(in text: String) -> [String] {
        var out: [String] = []
        var search = text.startIndex
        while let r = text.range(of: suiteAttribute, range: search ..< text.endIndex) {
            let attr = attributeText(in: text, from: r.lowerBound)
            if !attr.content.isEmpty { out.append(attr.content) }
            search = r.upperBound
        }
        return out
    }

    /// Every type declared in `text` (a suite is a struct, class, enum or actor; helpers come along, harmlessly).
    static func typeNames(in text: String) -> [String] {
        let pattern = #"(?m)^\s*(?:(?:final|private|fileprivate|internal|public)\s+)*(?:struct|class|enum|actor)\s+(\w+)"#
        guard let re = try? NSRegularExpression(pattern: pattern) else { return [] }
        let ns = text as NSString
        return re.matches(in: text, range: NSRange(location: 0, length: ns.length)).map { ns.substring(with: $0.range(at: 1)) }
    }

    /// The T1 tests in one file: all of them when the file is T1 by glob or path, else the ones T1 by name.
    private static func t1Tests(in file: URL, text: String, list: KnownIssues.List) -> [ParsedTest] {
        let all = tests(in: text)
        if KnownIssues.isT1(file: file.path, in: list) { return all }
        return all.filter { KnownIssues.isT1(name: $0.name, in: list) }
    }

    /// A file under RetrospectTests that holds at least one T1 test, with those tests.
    struct T1File {
        var file: URL
        var text: String
        var tests: [ParsedTest]
    }

    private static func t1TestFiles(in list: KnownIssues.List) throws -> [T1File] {
        try swiftFiles(under: KnownIssues.root).compactMap { file in
            let text = try String(contentsOf: file, encoding: .utf8)
            let tests = t1Tests(in: file, text: text, list: list)
            return tests.isEmpty ? nil : T1File(file: file, text: text, tests: tests)
        }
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

    // MARK: (c) no silencer in a T1 file, nor on a T1 test anywhere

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

    @Test("(c) no T1 test anywhere, by glob or by name, carries a silencer: trait, wrapper, skip or dead code")
    func noSilencerOnT1TestsAnywhere() throws {
        let list = try KnownIssues.load()
        let files = try Self.t1TestFiles(in: list)
        #expect(files.count >= 25, "T1 tests live under the globs and, by name, in the feature suites")
        let byName = "RetrospectTests/Platform/AppEnvironmentTests.swift"
        #expect(files.contains { Self.relative($0.file) == byName }, "AppEnvironmentTests has tests that are T1 by name")
        for entry in files {
            let path = Self.relative(entry.file)
            for token in Self.fileSilencers {
                #expect(!entry.text.contains(token), "\(path) holds a T1 test and contains \(token)")
            }
            for suite in Self.suiteAttributes(in: entry.text) {
                for token in Self.traitSilencers {
                    #expect(!suite.contains(token), "\(path): a suite holding a T1 test carries \(token)")
                }
            }
            for test in entry.tests {
                for token in Self.traitSilencers {
                    #expect(!test.attribute.contains(token), "\(path): T1 test \"\(test.name)\" carries \(token)")
                }
                #expect(!test.body.contains(Self.knownIssueCall),
                        "\(path): T1 test \"\(test.name)\" wraps a known issue, which turns its failure green")
            }
        }
    }

    // MARK: (d) the plan drops no T1 suite

    @Test("(d) Platform.xctestplan enables every target and skips or deselects no T1 suite")
    func planKeepsT1Suites() throws {
        let list = try KnownIssues.load()
        var suites: [String] = []
        for entry in try Self.t1TestFiles(in: list) { suites += Self.typeNames(in: entry.text) }
        #expect(suites.contains("CreateEntryEndpointTests"), "suite names are read from the declarations, not from file names")
        #expect(suites.contains("NonceTests"))
        let planURL = KnownIssues.root.deletingLastPathComponent().appendingPathComponent("Platform.xctestplan")
        let plan = try JSONSerialization.jsonObject(with: Data(contentsOf: planURL)) as? [String: Any]
        let targets = plan?["testTargets"] as? [[String: Any]] ?? []
        #expect(!targets.isEmpty)
        func names(_ suite: String, _ id: String) -> Bool {
            id == suite || id.hasPrefix(suite + "/") || id.hasSuffix("/" + suite) || id.contains("/" + suite + "/")
        }
        for target in targets {
            #expect(target["enabled"] as? Bool != false, "a test target is disabled in the plan")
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

    @Test("(e) every known-issue wrapper in RetrospectTests has a listed non-T1 entry with a fix bite")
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
                #expect(!KnownIssues.isT1(file: path, name: entry.test, in: list), "\(path): \(entry.test) is T1; a known-issue wrapper would hide its failure")
            }
            for test in Self.tests(in: text) where test.body.contains(Self.knownIssueCall) {
                #expect(!KnownIssues.isT1(file: path, name: test.name, in: list), "\(path): \"\(test.name)\" is T1 and wraps a known issue")
            }
        }
        #expect(found >= 1, "the struggle wrapper should be found")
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
            let test = Self.tests(in: text).first { $0.name == issue.test }
            #expect(test != nil, "\(issue.file): no @Test named \(issue.test), so the skip id is not the real test name")
            #expect(test?.attribute.contains(".knownIssueSkip" + Self.open + "\"\(issue.test)\")") == true,
                    "\(issue.file): the skip trait on \(issue.test) does not use the listed id")
        }
    }

    // MARK: the parser

    // assembled, so the wrapper call never appears whole in this file (it is scanned by (e) too)
    private static let sample = """
    @Suite(.timeLimit(.minutes(1)))
    struct SampleTests {
        @Test("live(launch:) keeps its options", .tags(.x))
        func options() {
            \(knownIssueCall)"x") { }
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
        let tests = Self.tests(in: Self.sample)
        #expect(tests.map(\.name) == ["live(launch:) keeps its options", "plain()", "a (parenthesised) plain name"])
        #expect(tests[0].attribute == "@Test(\"live(launch:) keeps its options\", .tags(.x))")
        #expect(tests[0].body.contains(Self.knownIssueCall))
        #expect(!tests[1].body.contains(Self.knownIssueCall))
        #expect(tests[1].attribute == "@Test")
        #expect(Self.suiteAttributes(in: Self.sample) == ["(.timeLimit(.minutes(1)))"])
        #expect(Self.typeNames(in: Self.sample) == ["SampleTests", "Helper", "Nested"])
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

    @Test("the trait: no-op without a list or an entry, skip only for a listed non-T1 test whose id is its display name")
    func decisions() {
        let file = "/x/Retrospect/RetrospectTests/Features/Foo/FooTests.swift"
        #expect(KnownIssues.decision(for: "a slow sample", test: "a slow sample", file: file, in: nil) == .run)
        #expect(KnownIssues.decision(for: "not listed", test: "not listed", file: file, in: Self.fakeList) == .run)
        #expect(KnownIssues.decision(for: "a tagged one", test: "a tagged one", file: file, in: Self.fakeList) == .run)
        #expect(KnownIssues.decision(for: "a slow sample", test: "a slow sample", file: file, in: Self.fakeList) == .skip(fixBite: "X.fix"))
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
        #expect(KnownIssues.decision(for: "anything", test: "anything", file: t1File, in: nil) == .run,
                "without a list there is nothing to skip, so nothing to refuse")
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
