//
//  PerformanceTags.swift
//  F62: the script is written for the voice, with performance tags in square brackets ("[excited]",
//  "[laughs softly]", "[pause]"). The voice reads them as direction; a person reading along must never
//  see them. This is the one place that takes them out of words shown on screen: lines, titles, the
//  brief's parts, share text. What goes to voice generation is not touched (it never passes here).
//
import Foundation

extension Flows {
    enum PerformanceTags {
        /// A bracketed run of letters (a direction, not a number or a citation): "[excited]", "[sighs]",
        /// "[whispering softly]". A bracket followed by "(" is a markdown link and stays; so does anything
        /// with digits or punctuation inside ("[1]", "[sic.]").
        private static let tag = /\s*\[[A-Za-z][A-Za-z' -]{0,40}\](?!\()/

        /// `text` without its performance tags: the space a tag sat in closes up, a tag at the start leaves
        /// no leading space, and a tag before a full stop leaves the full stop where the sentence ends.
        static func stripped(_ text: String) -> String {
            guard text.contains("[") else { return text }
            var result = text.replacing(tag) { match in
                // keep one space when the tag sat between two words ("so [pause] here" -> "so here")
                let before = text[..<match.range.lowerBound].last
                let after = text[match.range.upperBound...].first
                let hadSpace = match.output.first?.isWhitespace == true
                if hadSpace, let before, !before.isWhitespace, let after, !after.isWhitespace, !".,!?;:".contains(after) {
                    return " "
                }
                return ""
            }
            result = result.replacing(/[ ]{2,}/, with: " ")
            return result.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }
}

extension String {
    /// The words as a person sees them: performance tags taken out (F62).
    var withoutPerformanceTags: String {
        Flows.PerformanceTags.stripped(self)
    }
}
