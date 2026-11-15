//
//  EntryWords.swift
//  V2.journal (dark): how the drawer (JR-3) and the entry page (JR-4) word a day and a time, as
//  Paper writes them: "today", "yesterday", else "sun 19 oct" from the contract's local day; "9:12"
//  and "22:40" in the person's time zone. Fixed words whatever the phone's language (lowercase app).
//  J.titles: an entry's one-line title in a list: the server's short title when it has written one, else
//  the person's first words, cut at a whole word (the brain has the same rule, `firstWords` in
//  src/titles/title.ts, and the same test cases).
//
import Foundation

enum EntryWords {
    /// "today", "yesterday", else "sun 19 oct".
    static func dayLabel(_ day: String, today: String) -> String {
        guard let date = Self.day(day), let now = Self.day(today) else { return day }
        let days = utc.dateComponents([.day], from: date, to: now).day ?? 0
        switch days {
        case 0: return "today"
        case 1: return "yesterday"
        default: return date.formatted(dayFormat).lowercased()
        }
    }

    /// "9:12", "22:40": the hour without a leading zero.
    static func time(_ date: Date, in zone: TimeZone) -> String {
        var calendar = utc
        calendar.timeZone = zone
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        let minute = parts.minute ?? 0
        return "\(parts.hour ?? 0):\(minute < 10 ? "0" : "")\(minute)"
    }

    private static let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        return calendar
    }()

    /// "Sun 19 Oct", lowercased on use.
    private static let dayFormat = Date.VerbatimFormatStyle(
        format: "\(weekday: .abbreviated) \(day: .defaultDigits) \(month: .abbreviated)",
        locale: Locale(identifier: "en_US_POSIX"),
        timeZone: utc.timeZone,
        calendar: utc
    )

    private static func day(_ day: String) -> Date? {
        let parts = day.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return utc.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }
}

// MARK: - Titles (J.titles)

extension EntryWords {
    /// The longest a title is, in characters: the server's own limit for the titles it writes.
    static let titleLimit = 32

    /// Never the start of a title, wherever they sit in the opening.
    private static let fillerAnywhere: Set<String> = [
        "oh", "ooh", "dude", "bro", "um", "umm", "uh", "uhh", "uhm", "erm", "er", "hmm", "hm", "yeah", "yep", "yup",
        "ok", "okay", "lol", "haha", "hey", "hi", "hello",
    ]

    /// Filler only when the words open with them ("so", "well", "like" are real words elsewhere).
    private static let fillerLeading: Set<String> = [
        "so", "well", "like", "right", "anyway", "anyways", "basically", "honestly", "literally", "actually", "look",
        "listen", "alright", "just",
    ]

    /// An entry's title in a list: the server's title once it has one, else the first words.
    static func title(of entry: Flows.Journal.Entry) -> String {
        if let title = entry.title?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty {
            return title
        }
        return firstWords(entry.text)
    }

    /// The person's first words, for a title until the server has written one. Opening filler ("oh dude,", "um so")
    /// is dropped; the cut is at a whole word within `limit` characters, at the end of the first sentence when that
    /// fits, and never inside a word (only a first word longer than the whole limit is clipped). Words that are
    /// nothing but filler stay as they are.
    static func firstWords(_ text: String, limit: Int = titleLimit) -> String {
        let all = text.split(whereSeparator: \.isWhitespace).map(String.init)
        let start = all.firstIndex { word in
            let plain = Self.bare(word)
            return !plain.isEmpty && !fillerAnywhere.contains(plain) && !fillerLeading.contains(plain)
        }
        let kept = start.map { Array(all[$0...]) } ?? all
        guard let first = kept.first else { return "" }
        if first.count > limit {
            return String(first.prefix(limit))
        }
        var words: [String] = []
        var length = 0
        for word in kept {
            let next = length + (words.isEmpty ? 0 : 1) + word.count
            if next > limit {
                break
            }
            words.append(word)
            length = next
            if words.count >= 2, let last = word.last, sentenceEnds.contains(last) {
                break
            }
        }
        var cut = words.joined(separator: " ")
        while let last = cut.last, trailing.contains(last) {
            cut.removeLast()
        }
        return cut
    }

    private static let sentenceEnds: Set<Character> = [".", "!", "?"]
    private static let trailing: Set<Character> = [" ", ".", ",", ";", ":", "!", "?", "…", "—", "–", "-"]

    /// A word as the filler lists hold it: lowercase, no possessive, letters and digits only.
    private static func bare(_ word: String) -> String {
        var lower = word.lowercased()
        if lower.hasSuffix("'s") || lower.hasSuffix("’s") {
            lower.removeLast(2)
        }
        return String(lower.filter { $0.isLetter || $0.isNumber })
    }
}
