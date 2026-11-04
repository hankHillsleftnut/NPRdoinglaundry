import Foundation

enum RLongText {
    static let wordThreshold = 300

    static func isLong(_ text: String) -> Bool {
        words(in: text) >= wordThreshold
    }

    static func words(in text: String) -> Int {
        text.split(whereSeparator: \.isWhitespace).count
    }

    static func label(words: Int, kind: String = "long note") -> String {
        let count = words.formatted(.number.locale(Locale(identifier: "en_US")))
        return "\(kind) · \(count) \(words == 1 ? "word" : "words")"
    }
}
