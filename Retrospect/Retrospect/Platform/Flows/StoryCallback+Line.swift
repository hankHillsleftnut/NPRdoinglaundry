//
//  StoryCallback+Line.swift
//  The call back's one line (founder, 7 Dec: "make the notification that you send to the person custom to what you
//  learned about them"). It names the person's single most specific topic and gives a reason to open, from what the
//  app has on the phone when it sends: their onboarding answers first (their own words), then the first story's
//  title. It shows on a lock screen, so it names a topic and never a sensitive detail: anything with a number, money,
//  health, or what looks like a person's name is passed over. With nothing safe and specific, a plain line.
//  Pure, so it is tested without iOS; the words are the person's and are never logged.
//
import Foundation

extension LiveStoryCallback {
    /// With nothing specific that is safe to show.
    static let fallbackBody = "it's about you, and it's short. open it when you have a minute."

    /// Which answers may be named, most specific first, and the reason to open that follows each. Where they are
    /// (`namePlace`), who (`people`), what they carry (`struggle`) and `yesterday` are never named on a lock screen.
    static let answerReasons: [(key: Flows.QuestionKey, reason: String)] = [
        (.keepMeaning, "and one small way into it this week."),
        (.workingOn, "and what your week says about it."),
        (.onYourMind, "and why it keeps coming back."),
        (.thisWeek, "and one thing that could help it go well."),
        (.careMost, "and how much of your week it gets."),
        (.yearFromNow, "and how this week moves you toward it."),
    ]

    /// The longest topic, in words.
    static let topicWords = 6

    /// Pure: the notification's line, from the person's answers and the first story's title.
    static func body(answers: [Flows.QuestionKey: String], storyTitle: String?) -> String {
        for (key, reason) in answerReasons {
            if let answer = answers[key], let topic = safeTopic(answer) {
                return "\u{201C}\(topic)\u{201D}, \(reason)"
            }
        }
        if let storyTitle, let topic = safeTopic(storyTitle) {
            return "\(topic): what i found, in a few minutes."
        }
        return fallbackBody
    }

    /// Pure: the first clause of `text`, at most `topicWords` words, lowercase, "…" when cut; nil when it is empty or
    /// not safe for a lock screen.
    static func safeTopic(_ text: String) -> String? {
        let breaks = CharacterSet(charactersIn: ".,;:!?()\n\u{2014}\u{2013}")
        let clause = text.components(separatedBy: breaks).first { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? ""
        let words = clause.split(whereSeparator: \.isWhitespace).map(String.init).filter { $0 != "-" }
        guard !words.isEmpty, isSafe(words) else { return nil }
        let shown = words.prefix(topicWords).joined(separator: " ").lowercased()
        return words.count > topicWords ? "\(shown)\u{2026}" : shown
    }

    /// Words a lock screen never shows: health, money, and the hardest parts of a life.
    static let sensitiveStems = [
        "health", "doctor", "therap", "diagnos", "medic", "pill", "sick", "cancer", "pregnan", "weight", "diet",
        "depress", "anxi", "panic", "suicid", "drink", "drunk", "sober", "rehab", "sex", "divorc", "died", "death",
        "funeral", "grief", "money", "debt", "loan", "rent", "salary", "pay", "bank", "broke", "mortgage", "fired",
    ]

    /// Pure: no digits or currency, no sensitive word, and no capitalised word past the first (a name, most likely;
    /// "I" and its contractions are fine).
    static func isSafe(_ words: [String]) -> Bool {
        let joined = words.joined(separator: " ")
        if joined.rangeOfCharacter(from: .decimalDigits) != nil || joined.contains(where: { "$£€¥%".contains($0) }) {
            return false
        }
        let lower = words.map { $0.lowercased().trimmingCharacters(in: .punctuationCharacters) }
        if lower.contains(where: { word in sensitiveStems.contains { word.hasPrefix($0) } }) {
            return false
        }
        let pronoun: Set = ["i", "i'm", "i've", "i'll", "i'd", "i\u{2019}m", "i\u{2019}ve", "i\u{2019}ll", "i\u{2019}d"]
        return !words.dropFirst().contains { word in
            guard let first = word.first, first.isUppercase else { return false }
            return !pronoun.contains(word.lowercased())
        }
    }
}
