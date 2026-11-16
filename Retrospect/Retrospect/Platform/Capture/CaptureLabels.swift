//
//  CaptureLabels.swift
//  L-live (change 53): where a captured thought was filed, until the brain gives one short label
//  (LA5). A local stub reads the phone's own transcript and answers only from the short safe list
//  (spec §5): a place, never a person or anything private. Unsure means no label, and the card
//  says "saved to your journal" instead.
//
import Foundation

extension Platform {
    enum Capture {}
}

extension Platform.Capture {
    enum LabelStub {
        /// The safe places, and the words that point at each.
        static let places: [(place: String, words: Set<String>)] = [
            ("work", ["work", "meeting", "boss", "launch", "project", "deadline", "client", "office", "team", "shipped", "ship", "investor", "pitch"]),
            ("health", ["sleep", "slept", "run", "ran", "gym", "tired", "doctor", "workout", "headache", "walk", "ate", "eating"]),
            ("family", ["mum", "mom", "dad", "sister", "brother", "family", "kids", "son", "daughter", "parents", "grandma", "grandpa"]),
            ("money", ["money", "rent", "budget", "spent", "spend", "salary", "savings", "paid", "bill", "bills"]),
        ]

        /// The place with the most matching words; nil when nothing matches or two places tie.
        static func label(for transcript: String) -> String? {
            let words = transcript.lowercased()
                .components(separatedBy: CharacterSet.letters.inverted)
                .filter { !$0.isEmpty }
            guard !words.isEmpty else { return nil }
            let counts = places.map { place in (place.place, words.filter { place.words.contains($0) }.count) }
            let best = counts.map(\.1).max() ?? 0
            let winners = counts.filter { $0.1 == best }
            guard best > 0, winners.count == 1 else { return nil }
            return winners[0].0
        }
    }
}
