import Foundation

/// P.flake: the structural scan behind `KnownIssuesTests` (c) and (e). Pure functions over source text, so every
/// silencer form is pinned by an in-memory sample as well as by the walk over the repo.
enum KnownIssuesScan {
    // The banned tokens are assembled so this file never contains them whole (it is scanned too).
    static let open = "("
    static let knownIssueCall = "withKnownIssue" + open
    /// The known-issue wrapper in any form: with arguments and a closure, or a bare trailing closure.
    static let knownIssuePattern = "withKnownIssue" + "\\s*[({]"
    private static let testAttribute = "@Test"
    private static let suiteAttribute = "@Suite"

    // MARK: the allowlist: what a T1 test or suite may carry

    /// The traits a T1 `@Test` or `@Suite` may carry. Anything else (`.disabled`, `.enabled(if: false)`, `.bug`,
    /// `.knownIssueSkip`, a `ConditionTrait`, a custom trait) is refused: a T1 test is never silenced.
    static let allowedTraits: [String] = [".tags" + open, ".timeLimit" + open, ".serialized"]

    /// The two environment gates a T1 test may be `.enabled(if:)` on: the test host's capabilities, not a known
    /// issue. Each must be declared in its file as a computed `static var <name>: Bool {` (never a stored value).
    static let environmentGates: [String] = ["isKeychainAvailable", "!isSimulator"]

    /// `#if` conditions a T1 file may use. Anything else (`false`, `!…`, `os(macOS)`, `os(watchOS)`…) compiles a
    /// T1 test out of the iOS run and is refused.
    private static let allowedConditionAtoms = #"\b(?:DEBUG|os\(iOS\)|targetEnvironment\(simulator\)|canImport\([\w.]+\)|swift\([^()]*\)|compiler\([^()]*\))"#

    /// Silencers refused anywhere in a T1 test body (and, for a T1-glob file, anywhere outside the attributes):
    /// label and regular expression.
    static let bodySilencers: [(label: String, pattern: String)] = [
        ("a known-issue wrapper (it turns a failure green)", knownIssuePattern),
        (".disabled", #"\.disabled\s*(?:\(\s*(?:if\s*:|")|\(\s*\)|[,)])"#),
        (".enabled(if:)", #"\.enabled\s*(?:\(\s*(?:if\s*:|")|\{)"#),
        ("ConditionTrait", "Condition" + "Trait"),
        ("XCTSkip", "XCT" + "Skip"),
        ("XCTExpectFailure", "XCT" + "ExpectFailure"),
        (".knownIssueSkip(", ".knownIssueSkip" + open),
        ("@available(*, unavailable)", #"@available\([^)]*\b(?:unavailable|obsoleted)\b"#),
    ]

    static func matches(_ pattern: String, _ text: String) -> Bool {
        text.range(of: pattern, options: .regularExpression) != nil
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
        while i < text.endIndex, text[i].isLetter || text[i] == "@" {
            i = text.index(after: i)
        }
        guard i < text.endIndex, text[i] == "(" else { return ("", i) }
        guard let close = matchingClose(in: text, from: i, open: "(", close: ")") else { return (String(text[i...]), text.endIndex) }
        return (String(text[i ... close]), text.index(after: close))
    }

    /// The index of the bracket that closes the one at `from`, with string literals kept whole; nil when unbalanced.
    static func matchingClose(in text: String, from: String.Index, open: Character, close: Character) -> String.Index? {
        var depth = 0
        var inString = false
        var j = from
        while j < text.endIndex {
            let c = text[j]
            if inString {
                if c == "\\" {
                    j = text.index(after: j)
                    if j == text.endIndex {
                        break
                    }
                } else if c == "\"" {
                    inString = false
                }
            } else if c == "\"" {
                inString = true
            } else if c == open {
                depth += 1
            } else if c == close {
                depth -= 1
                if depth == 0 {
                    return j
                }
            }
            j = text.index(after: j)
        }
        return nil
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
                if let e = s.first {
                    out.append(e); s = s.dropFirst()
                }
            } else if c == "\"" {
                return out
            } else {
                out.append(c)
                s = s.dropFirst()
            }
        }
        return out
    }

    /// The top-level arguments of an attribute's content `( … )`, trimmed, with strings and nested brackets whole.
    static func topLevelArguments(ofAttribute content: String) -> [String] {
        guard content.hasPrefix("("), content.hasSuffix(")"), content.count >= 2 else { return [] }
        let inner = content.dropFirst().dropLast()
        var out: [String] = []
        var current = ""
        var depth = 0
        var inString = false
        var i = inner.startIndex
        while i < inner.endIndex {
            let c = inner[i]
            if inString {
                current.append(c)
                if c == "\\", inner.index(after: i) < inner.endIndex {
                    i = inner.index(after: i)
                    current.append(inner[i])
                } else if c == "\"" {
                    inString = false
                }
            } else if c == "\"" {
                inString = true
                current.append(c)
            } else if c == "(" || c == "[" || c == "{" {
                depth += 1
                current.append(c)
            } else if c == ")" || c == "]" || c == "}" {
                depth -= 1
                current.append(c)
            } else if c == ",", depth == 0 {
                out.append(current)
                current = ""
            } else {
                current.append(c)
            }
            i = inner.index(after: i)
        }
        out.append(current)
        return out.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    /// The name of the function declared after an attribute, for tests with no display name.
    static func functionName(after text: Substring) -> String {
        guard let range = text.range(of: "func ") else { return "" }
        let rest = text[range.upperBound...]
        return String(rest.prefix { $0.isLetter || $0.isNumber || $0 == "_" }) + "()"
    }

    /// The statements of the function declared first in `text` (the test's own body), with comments and blank
    /// space removed; nil when no function body is found.
    static func functionStatements(in text: String) -> String? {
        guard let funcRange = text.range(of: #"\bfunc\s"#, options: .regularExpression),
              let brace = text[funcRange.upperBound...].firstIndex(of: "{"),
              let close = matchingClose(in: text, from: brace, open: "{", close: "}") else { return nil }
        var body = String(text[text.index(after: brace) ..< close])
        body = body.replacingOccurrences(of: #"//[^\n]*"#, with: "", options: .regularExpression)
        body = body.replacingOccurrences(of: #"/\*[\s\S]*?\*/"#, with: "", options: .regularExpression)
        return body.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// `text` with the module-qualified attributes (`@Testing.Test`, `@Testing.Suite`) written as the bare ones,
    /// so a qualified attribute is parsed and judged like any other.
    static func unqualified(_ text: String) -> String {
        text.replacingOccurrences(of: #"@\s*Testing\s*\.\s*(Test|Suite)\b"#, with: "@$1", options: .regularExpression)
    }

    /// Which characters of `text` are code: false inside a comment (`//`, `/* */`, nested) or a string literal
    /// (`"…"`, `"""…"""`, `#"…"#`), so an `@Test` written in a comment or a string is not an attribute.
    static func codeMask(_ text: String) -> [Bool] {
        let c = Array(text)
        var mask = [Bool](repeating: true, count: c.count)
        func at(_ i: Int, _ s: String) -> Bool {
            let p = Array(s)
            return i + p.count <= c.count && Array(c[i ..< i + p.count]) == p
        }
        var i = 0
        while i < c.count {
            if at(i, "//") {
                while i < c.count, c[i] != "\n" {
                    mask[i] = false; i += 1
                }
            } else if at(i, "/*") {
                var depth = 0
                while i < c.count {
                    if at(i, "/*") {
                        depth += 1; mask[i] = false; mask[i + 1] = false; i += 2
                    } else if at(i, "*/") {
                        depth -= 1; mask[i] = false; mask[i + 1] = false; i += 2
                        if depth == 0 { break }
                    } else {
                        mask[i] = false; i += 1
                    }
                }
            } else if c[i] == "#" || c[i] == "\"" {
                var hashes = 0
                while i + hashes < c.count, c[i + hashes] == "#" {
                    hashes += 1
                }
                guard i + hashes < c.count, c[i + hashes] == "\"" else { i += max(hashes, 1); continue }
                let quote = at(i + hashes, "\"\"\"") ? "\"\"\"" : "\""
                let close = quote + String(repeating: "#", count: hashes)
                i += hashes + quote.count
                while i < c.count, !at(i, close) {
                    if hashes == 0, c[i] == "\\" {
                        mask[i] = false; i += 1
                        if i == c.count { break }
                    }
                    mask[i] = false; i += 1
                }
                i += close.count
            } else {
                i += 1
            }
        }
        return mask
    }

    /// Where each `attribute` (`@Test`, `@Suite`) starts in `text`, in code only (not in a comment or a string).
    static func attributeStarts(_ attribute: String, in text: String) -> [String.Index] {
        let mask = codeMask(text)
        var starts: [String.Index] = []
        var search = text.startIndex
        while let r = text.range(of: attribute, range: search ..< text.endIndex) {
            let after = r.upperBound
            if after == text.endIndex || !(text[after].isLetter || text[after].isNumber),
               mask[text.distance(from: text.startIndex, to: r.lowerBound)] {
                starts.append(r.lowerBound)
            }
            search = after
        }
        return starts
    }

    /// Every `@Test` in `text` (bare or `@Testing.Test`), in order. Each test's `body` reaches to the next `@Test`.
    static func tests(in source: String) -> [ParsedTest] {
        let text = unqualified(source)
        let starts = attributeStarts(testAttribute, in: text)
        return starts.enumerated().map { n, start in
            let attr = attributeText(in: text, from: start)
            let bodyEnd = n + 1 < starts.count ? starts[n + 1] : text.endIndex
            let body = text[min(attr.end, bodyEnd) ..< bodyEnd]
            let name = displayName(inAttribute: attr.content) ?? functionName(after: body)
            return ParsedTest(name: name, attribute: testAttribute + attr.content, body: String(body))
        }
    }

    /// The content of every `@Suite(...)` attribute in `text`.
    static func suiteAttributes(in source: String) -> [String] {
        let text = unqualified(source)
        return attributeStarts(suiteAttribute, in: text).map { attributeText(in: text, from: $0).content }.filter { !$0.isEmpty }
    }

    /// `text` with the content of every `@Test(...)` and `@Suite(...)` attribute blanked, so a file-level scan
    /// sees only what the attributes do not (the attributes are judged by the allowlist instead).
    static func withoutAttributes(_ text: String) -> String {
        let source = unqualified(text)
        var out = Array(source)
        for attribute in [testAttribute, suiteAttribute] {
            for start in attributeStarts(attribute, in: source) {
                let from = source.distance(from: source.startIndex, to: start) + attribute.count
                let to = source.distance(from: source.startIndex, to: attributeText(in: source, from: start).end)
                for k in from ..< max(from, to) {
                    out[k] = " "
                }
            }
        }
        return String(out)
    }

    /// Every type declared in `text` (a suite is a struct, class, enum or actor; helpers come along, harmlessly).
    static func typeNames(in text: String) -> [String] {
        // attributes on the same line (`@MainActor`, `@Suite(.serialized)`) and `nonisolated` come along
        let pattern = #"(?m)^\s*(?:@[\w.]+(?:\([^\n]*?\))?\s+)*(?:(?:final|private|fileprivate|internal|public|nonisolated)\s+)*(?:struct|class|enum|actor)\s+(\w+)"#
        guard let re = try? NSRegularExpression(pattern: pattern) else { return [] }
        let ns = text as NSString
        return re.matches(in: text, range: NSRange(location: 0, length: ns.length)).map { ns.substring(with: $0.range(at: 1)) }
    }

    // MARK: the structural scan

    /// Why an attribute's traits are not allowed on a T1 test or suite: one line per refused argument.
    static func traitViolations(inAttribute content: String, isSuite: Bool, fileText: String) -> [String] {
        var args = topLevelArguments(ofAttribute: content)
        if args.first?.hasPrefix("\"") == true {
            args.removeFirst()
        }
        var out: [String] = []
        for arg in args {
            if !isSuite, arg.hasPrefix("arguments:") {
                // an empty literal (`[]`, `[:]`) or an empty collection initializer (`[String]()`, `[K: V]()`,
                // `Array<Int>()`, `.init()`); any other call (`[3, 1].sorted()`) is a real collection and passes
                if matches(#"^arguments:\s*(?:\[\s*:?\s*\]|(?:\[[^\[\]()]*\]|(?:Array|ContiguousArray|Set|Dictionary)\s*<[^()]*>)?\s*(?:\.init)?\s*\(\s*\))$"#, arg) {
                    out.append("\(arg) runs the test zero times")
                }
                continue
            }
            if allowedTraits.contains(where: { arg.hasPrefix($0) }) {
                continue
            }
            if let gate = environmentGate(in: arg) {
                let name = gate.hasPrefix("!") ? String(gate.dropFirst()) : gate
                if matches(#"static\s+var\s+"# + name + #"\s*:\s*Bool\s*\{"#, fileText) {
                    continue
                }
                out.append("\(arg) gates on \(name), which is not a computed static var in the file")
                continue
            }
            let allowed = allowedTraits.joined(separator: " ") + ", or .enabled(if:) on " + environmentGates.joined(separator: "/")
            out.append("carries \(arg), not an allowed trait (\(allowed))")
        }
        return out
    }

    /// The environment gate an `.enabled(if: <gate>, "<reason>")` argument names, when it is one of the allowed ones.
    static func environmentGate(in arg: String) -> String? {
        let pattern = #"^\.enabled\(if:\s*(!?[A-Za-z_]\w*)\s*,\s*""#
        guard let re = try? NSRegularExpression(pattern: pattern),
              let m = re.firstMatch(in: arg, range: NSRange(arg.startIndex..., in: arg)),
              let r = Range(m.range(at: 1), in: arg) else { return nil }
        let gate = String(arg[r])
        return environmentGates.contains(gate) ? gate : nil
    }

    /// `#if` / `#elseif` conditions in `text` that could compile a T1 test out of the iOS run.
    static func conditionViolations(in text: String) -> [String] {
        guard let re = try? NSRegularExpression(pattern: #"(?m)^\s*#(?:if|elseif)\s+(.*)$"#) else { return [] }
        let ns = text as NSString
        var out: [String] = []
        for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            let condition = ns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespaces)
            let stripped = condition.replacingOccurrences(of: allowedConditionAtoms, with: "", options: .regularExpression)
            if !matches(#"^[\s&|()]*$"#, stripped) {
                out.append("#if \(condition) compiles code out of the iOS run")
            }
        }
        return out
    }

    /// Every way the text (a test body, or a whole file outside its attributes) silences a test.
    static func silencerViolations(in text: String) -> [String] {
        bodySilencers.filter { matches($0.pattern, text) }.map(\.label) + conditionViolations(in: text)
    }

    /// Every way one file silences a T1 test: its T1 tests' attributes and bodies, its suites' attributes, the
    /// compile-out forms anywhere in the file, and (for a file wholly T1) every silencer anywhere outside the
    /// attributes. Empty for a clean file. `path` is used only in the messages.
    static func violations(path: String, text source: String, list: KnownIssues.List) -> [String] {
        let text = unqualified(source)
        let wholeFile = KnownIssues.isT1(file: path, in: list)
        let all = tests(in: text)
        let t1 = wholeFile ? all : all.filter { KnownIssues.isT1(name: $0.name, in: list) }
        guard !t1.isEmpty else { return [] }
        var out: [String] = []
        for suite in suiteAttributes(in: text) {
            out += traitViolations(inAttribute: suite, isSuite: true, fileText: text).map { "\(path): a suite holding a T1 test \($0)" }
        }
        for test in t1 {
            let attr = String(test.attribute.dropFirst(testAttribute.count))
            out += traitViolations(inAttribute: attr, isSuite: false, fileText: text).map { "\(path): T1 test \"\(test.name)\" \($0)" }
            out += silencerViolations(in: test.body).map { "\(path): T1 test \"\(test.name)\": \($0)" }
            if let statements = functionStatements(in: test.body), statements.isEmpty || statements == "return" {
                out.append("\(path): T1 test \"\(test.name)\" has no body but `\(statements)`")
            }
        }
        let outside = withoutAttributes(text)
        if wholeFile {
            out += silencerViolations(in: outside).map { "\(path) (a T1 file): \($0)" }
        } else {
            // outside a T1 test's own body, only what compiles the test out can reach it
            out += conditionViolations(in: outside).map { "\(path) holds a T1 test: \($0)" }
            let compileOut = bodySilencers.filter { $0.label.hasPrefix("@available") }
            out += compileOut.filter { matches($0.pattern, outside) }.map { "\(path) holds a T1 test and contains \($0.label)" }
        }
        return Array(NSOrderedSet(array: out)) as? [String] ?? out
    }
}
