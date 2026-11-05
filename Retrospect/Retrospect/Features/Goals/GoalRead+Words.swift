import Foundation

enum GoalReadWords {
    static let title = "goals"
    static let guess = "Retro thinks"
    static let footer = "This is what Retro is noticing so far. It can be wrong."
    static let empty = "What you want and what you're working towards will appear here. Retro looks for these in what you write or say."
    static let offline = "you're offline"
    static let failed = "retro couldn't load this. try again."
    static let retry = "try again"

    static func label(for key: String) -> String? {
        switch key {
        case "wants": "what you want"
        case "shootingToward": "what you're shooting towards"
        case "whereTheyAre": "where you are"
        case "couldAchieve": "what you could achieve"
        default: nil
        }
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
