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
        kind + count(words: words)
    }

    /// The label after its kind (" · 4,200 words"), for the composer's pill, which draws it quieter (F565).
    static func count(words: Int) -> String {
        let count = words.formatted(.number.locale(Locale(identifier: "en_US")))
        return " · \(count) \(words == 1 ? "word" : "words")"
    }
}
