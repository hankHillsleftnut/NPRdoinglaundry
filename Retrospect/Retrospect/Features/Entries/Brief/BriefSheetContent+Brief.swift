//
//  BriefSheetContent+Brief.swift
//  JR.live.brief: the served brief (contract 02 §3: parts[].text / why / sources[].label) as JR-2's words.
//  The server gives a part no title, so the title is the part's first sentence (founder Q1, default); the
//  source line is the sources' labels (the door gives one only when it can cheaply), nil when there are none.
//
import Foundation

extension BriefSheetContent {
    /// A quiet day keeps Retro's one line and a note on how short today's brief is (GQ9-0).
    static let quietNote = "a quiet day"

    init(brief: Flows.Journal.Brief) {
        switch brief.kind {
        case .quiet:
            self.init(kind: .quiet(line: brief.parts.first?.text ?? "", note: Self.quietNote))
        case .brief, .unknown:
            self.init(kind: .brief(parts: brief.parts.map { part in
                Part(title: Self.title(of: part.text), why: part.why, source: Self.source(of: part.sources), text: part.text)
            }))
        }
    }

    /// The part's first sentence: up to the first ". " (the full stop is dropped), "? " or "! " (kept); else the
    /// whole text. Trimmed; a lone closing full stop is dropped too.
    static func title(of text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let ends = [". ", "? ", "! "].compactMap { mark in trimmed.range(of: mark).map { (mark: mark, range: $0) } }
        if let first = ends.min(by: { $0.range.lowerBound < $1.range.lowerBound }) {
            let keepsMark = first.mark != ". "
            let end = keepsMark ? trimmed.index(after: first.range.lowerBound) : first.range.lowerBound
            return String(trimmed[..<end]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return trimmed.hasSuffix(".") ? String(trimmed.dropLast()).trimmingCharacters(in: .whitespaces) : trimmed
    }

    /// "the link you sent · tuesday": the non-empty labels, joined; nil when none.
    static func source(of sources: [Flows.Journal.SourceRef]) -> String? {
        let labels = sources.compactMap(\.label).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        return labels.isEmpty ? nil : labels.joined(separator: " · ")
    }
}
