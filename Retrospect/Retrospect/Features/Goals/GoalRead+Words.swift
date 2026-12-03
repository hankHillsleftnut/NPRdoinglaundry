import Foundation

enum GoalReadWords {
    static let title = "goals"
    static let guess = "Retro thinks"
    static let footer = "This is what Retro is noticing so far. It can be wrong."
    static let empty = "What you want and what you're working towards will appear here. Retro looks for these in what you write or say."
    static let offline = "you're offline"
    static let failed = "retro couldn't load this. try again."

    /// The ring card's next step (change 16, board 4C): "next: <what you could achieve>", marked when it's a guess.
    static func next(_ text: String, isGuess: Bool = false) -> String {
        "\(marked("next", isGuess: isGuess)): \(text)"
    }

    /// The goal card's status line (where you are, F536): your words as they are, or "retro thinks: …" for a guess.
    static func status(_ text: String, isGuess: Bool = false) -> String {
        isGuess ? "\(guess.lowercased()): \(text)" : text
    }

    /// A label with the guess marker after it when the line is Retro's guess: "where you are · retro thinks".
    static func marked(_ label: String, isGuess: Bool) -> String {
        isGuess ? "\(label) · \(guess.lowercased())" : label
    }

    static func label(for key: String) -> String? {
        switch key {
        case "wants": "what you want"
        case "shootingToward": "what you're shooting towards"
        case "whereTheyAre": "where you are"
        case "couldAchieve": "what you could achieve"
        default: nil
        }
    }

    /// The evidence line's label for the server's evidence kind. A kind this doesn't know shows no label.
    static func evidenceLabel(for kind: String) -> String? {
        switch kind {
        case "excerpt": "your words"
        case "goal_title": "your goal"
        case "hypothesis": "your reply"
        case "entry": "journal"
        case "calendar": "calendar"
        case _ where kind.hasPrefix("answer_") && kind.count > "answer_".count: "your answer"
        default: nil
        }
    }

    /// "your words · tue 4 nov", or just the date when the kind has no label.
    static func evidenceMeta(kind: String, at date: Date, timeZone: TimeZone = .current) -> String {
        let day = Self.date(date, timeZone: timeZone)
        guard let label = evidenceLabel(for: kind) else { return day }
        return "\(label) · \(day)"
    }

    static func date(_ date: Date, timeZone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = timeZone
        formatter.dateFormat = "EEE d MMM"
        return formatter.string(from: date).lowercased()
    }
}
