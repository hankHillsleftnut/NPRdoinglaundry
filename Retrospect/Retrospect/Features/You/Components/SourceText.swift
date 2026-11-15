//
//  SourceText.swift
//  V2.you · a source's text read as headings and text (change 23, F103; Paper "5 · You and search",
//  frame 3). A connected document arrives as markdown or as plain lines; the page showed it raw, "#",
//  "**" and "[]" included. This reads it into blocks once, off the main thread, so the page only draws:
//  - a line is a block (the connectors write a paragraph per line; nothing here re-joins lines);
//  - "#" lines are headings, "-", "*", "+", "1." and "[ ]" lines are list rows, ">" is a quote, a fenced
//    run is code, "---" is a rule, a table row is its cells in a line;
//  - inside a line, Foundation's own markdown reading gives strong, emphasis and code; a link keeps
//    its words and loses its address (a source page opens nothing: your words and records are read
//    here, not browsed from here); images, reference definitions and empty "[]" are dropped;
//  - text that isn't markdown comes through as it is: `"[name] feedback"` keeps its brackets.
//  Pure and Sendable: tested without rendering.
//
import Foundation

enum SourceText {
    enum Marker: Hashable, Sendable {
        case bullet
        /// "2." as written.
        case number(String)
        case box(done: Bool)
    }

    enum Block: Hashable, Sendable {
        /// 1...6.
        case heading(level: Int, text: AttributedString)
        case paragraph(AttributedString)
        /// `depth` 0 is the outer list.
        case item(marker: Marker, depth: Int, text: AttributedString)
        case quote(AttributedString)
        case code(String)
        case rule

        /// The block's characters, for tests and VoiceOver.
        var plain: String {
            switch self {
            case let .heading(_, text), let .paragraph(text), let .item(_, _, text), let .quote(text): String(text.characters)
            case let .code(text): text
            case .rule: ""
            }
        }
    }

    /// The text as blocks, without a first heading that only repeats `title`: the page draws the name
    /// itself, and a document's text usually opens with it.
    static func blocks(_ text: String, under title: String) -> [Block] {
        var blocks = blocks(text)
        if case let .heading(_, first) = blocks.first,
           String(first.characters).compare(title, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame {
            blocks.removeFirst()
        }
        return blocks
    }

    /// The text as blocks, in order. Empty lines only separate.
    static func blocks(_ text: String) -> [Block] {
        var blocks: [Block] = []
        var fence: [String]?
        for raw in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            let line = String(raw)
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                if let lines = fence {
                    blocks.append(.code(lines.joined(separator: "\n")))
                    fence = nil
                } else {
                    fence = []
                }
                continue
            }
            if fence != nil {
                fence?.append(line)
                continue
            }
            if let block = block(line, trimmed: trimmed) {
                blocks.append(block)
            }
        }
        // a fence that never closed is still code, never lost
        if let lines = fence, !lines.isEmpty {
            blocks.append(.code(lines.joined(separator: "\n")))
        }
        return blocks
    }

    private static func block(_ line: String, trimmed: String) -> Block? {
        // an empty line, a lone "#" and a reference definition are not text
        guard !trimmed.isEmpty, !trimmed.allSatisfy({ $0 == "#" }), !isReferenceDefinition(trimmed) else { return nil }
        if isRule(trimmed) {
            return .rule
        }
        if let heading = heading(trimmed) {
            return heading
        }
        if trimmed.hasPrefix(">") {
            let text = inline(String(trimmed.drop { $0 == ">" || $0 == " " }))
            return text.characters.isEmpty ? nil : .quote(text)
        }
        if let item = item(line, trimmed: trimmed) {
            return item
        }
        if trimmed.hasPrefix("|"), trimmed.hasSuffix("|"), trimmed.count > 1 {
            return tableRow(trimmed)
        }
        let text = inline(trimmed)
        return text.characters.isEmpty ? nil : .paragraph(text)
    }

    private static func heading(_ trimmed: String) -> Block? {
        let level = trimmed.prefix { $0 == "#" }.count
        guard (1 ... 6).contains(level) else { return nil }
        let rest = trimmed.dropFirst(level)
        guard rest.isEmpty || rest.first == " " else { return nil }
        // "## title ##": the closing marks go too
        var words = rest.trimmingCharacters(in: .whitespaces)
        while words.hasSuffix("#") {
            words = String(words.dropLast()).trimmingCharacters(in: .whitespaces)
        }
        let text = inline(words)
        return text.characters.isEmpty ? nil : .heading(level: level, text: text)
    }

    private static func item(_ line: String, trimmed: String) -> Block? {
        let indent = line.prefix { $0 == " " || $0 == "\t" }.reduce(0) { $0 + ($1 == "\t" ? listIndent : 1) }
        let depth = min(indent / listIndent, maxDepth)
        var marker: Marker
        var rest: Substring
        if let first = trimmed.first, "-*+•".contains(first), trimmed.dropFirst().first == " " {
            marker = .bullet
            rest = trimmed.dropFirst(2)
        } else {
            let digits = trimmed.prefix(while: \.isNumber)
            let after = trimmed.dropFirst(digits.count)
            guard !digits.isEmpty, digits.count <= 3, let mark = after.first, mark == "." || mark == ")", after.dropFirst().first == " " else {
                return box(Substring(trimmed)).map { .item(marker: $0.0, depth: depth, text: inline(String($0.1))) }
            }
            marker = .number(digits + ".")
            rest = after.dropFirst(2)
        }
        if let (checked, words) = box(rest) {
            marker = checked
            rest = words
        }
        let text = inline(String(rest))
        return text.characters.isEmpty ? nil : .item(marker: marker, depth: depth, text: text)
    }

    /// "[ ] words", "[x] words": a task box and what follows it.
    private static func box(_ text: Substring) -> (Marker, Substring)? {
        for (mark, done) in [("[ ] ", false), ("[] ", false), ("[x] ", true), ("[X] ", true)] where text.hasPrefix(mark) {
            return (.box(done: done), text.dropFirst(mark.count))
        }
        return nil
    }

    private static func tableRow(_ trimmed: String) -> Block? {
        let cells = trimmed.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        // the divider under a table's head ("| --- | :-: |") is not text
        guard !cells.isEmpty, !cells.allSatisfy({ $0.allSatisfy { "-:= ".contains($0) } }) else { return nil }
        return .paragraph(inline(cells.joined(separator: " · ")))
    }

    private static func isRule(_ trimmed: String) -> Bool {
        let marks = trimmed.filter { !$0.isWhitespace }
        guard marks.count >= 3, let first = marks.first, "-*_=".contains(first) else { return false }
        return marks.allSatisfy { $0 == first }
    }

    /// "[image1]: <data:…>", "[1]: https://…": where a reference points, never words.
    private static func isReferenceDefinition(_ trimmed: String) -> Bool {
        trimmed.wholeMatch(of: /\[[^\]]+\]:\s*\S.*/) != nil
    }

    /// One line's words with strong, emphasis and code read, links reduced to their words, and images
    /// and empty brackets dropped.
    static func inline(_ line: String) -> AttributedString {
        var cleaned = line
            .replacing(/!\[[^\]]*\](\([^)]*\)|\[[^\]]*\])?/, with: "")
            .replacing(/\[\s*\]\([^)]*\)/, with: "")
            .replacing(/\[([^\]]+)\]\[[^\]]*\]/) { String($0.output.1) }
            .replacing(/\[\s*\]/, with: "")
            .replacing(/<br\s*\/?>/, with: " ")
        cleaned = cleaned.split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ")
        let options = AttributedString.MarkdownParsingOptions(
            allowsExtendedAttributes: false,
            interpretedSyntax: .inlineOnlyPreservingWhitespace,
            failurePolicy: .returnPartiallyParsedIfPossible
        )
        guard var text = try? AttributedString(markdown: cleaned, options: options) else {
            return AttributedString(cleaned)
        }
        // a source page opens nothing: a link keeps its words only
        text.link = nil
        return text
    }

    /// Spaces of indent that make one level of a nested list.
    private static let listIndent = 2
    private static let maxDepth = 4
}
