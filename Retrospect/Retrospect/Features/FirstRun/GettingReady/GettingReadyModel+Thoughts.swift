//
//  GettingReadyModel+Thoughts.swift
//  Dreaming callback (founder, 7 Dec): what getting ready is "thinking about", one line at a time, built from the
//  person's own onboarding answers: "what you said about …", then a short quote of their words (never for what they
//  are struggling with: that one is only named). With no answers, neutral lines. Pure, so it is tested without a
//  page; the words are the person's and are never logged.
//
import Foundation

extension GettingReadyModel {
    /// The thoughts' order: the work and the mind first, where you are and this week last.
    static let thoughtOrder: [Key] = [
        .workingOn, .onYourMind, .careMost, .struggle, .namePlace, .thisWeek, .yearFromNow, .keepMeaning, .people, .yesterday,
    ]

    /// What each answer was about, as a thought says it; a key not here is never named (retired, unknown).
    static let topics: [Key: String] = [
        .namePlace: "where you are",
        .workingOn: "what you're working on",
        .onYourMind: "what's on your mind",
        .careMost: "what you care about most",
        .struggle: "what you're carrying",
        .thisWeek: "this week",
        .yearFromNow: "a year from now",
        .keepMeaning: "what you keep meaning to change",
        .people: "the people around you",
        .yesterday: "yesterday",
    ]

    /// The longest quoted fragment, in words.
    static let fragmentWords = 6

    /// Pure: a short, gentle piece of an answer to quote: its first clause, at most `fragmentWords` words,
    /// lowercase (the page's voice), "…" when cut. Nil when nothing is left.
    static func fragment(of answer: String) -> String? {
        let breaks = CharacterSet(charactersIn: ".,;:!?()\n\u{2014}\u{2013}")
        let clause = answer.components(separatedBy: breaks).first { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? ""
        let words = clause.split(whereSeparator: \.isWhitespace).map(String.init).filter { $0 != "-" }
        guard !words.isEmpty else { return nil }
        let cut = words.count > fragmentWords
        let shown = words.prefix(fragmentWords).joined(separator: " ").lowercased()
        return cut ? "\(shown)\u{2026}" : shown
    }

    /// Pure: the thoughts for the person's answers, in `thoughtOrder`: "what you said about …", then a short quote
    /// of their own words (never for what they are struggling with: that one is only named). No answers: the
    /// neutral lines.
    static func thoughts(from answers: [Key: String]) -> [Flows.DreamLine] {
        var lines: [Flows.DreamLine] = []
        for key in thoughtOrder {
            guard let answer = answers[key], let topic = topics[key],
                  !answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            lines.append(Flows.DreamLine(id: "\(key.rawValue).about", text: "what you said about \(topic)"))
            if key != .struggle, let words = fragment(of: answer) {
                lines.append(Flows.DreamLine(id: "\(key.rawValue).words", text: "\u{201C}\(words)\u{201D}"))
            }
        }
        guard lines.isEmpty else { return lines }
        return neutralThoughts.enumerated().map { Flows.DreamLine(id: "neutral.\($0.offset)", text: $0.element) }
    }

    /// With no answers to think about.
    static let neutralThoughts = ["how your days usually go", "what you come back to", "what you want more of"]
}
