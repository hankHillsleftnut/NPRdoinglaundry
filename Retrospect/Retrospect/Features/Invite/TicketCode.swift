//
//  TicketCode.swift
//  C41.4: what the code tiles accept as the person types. The same alphabet and reading as
//  `Session.InviteCode` (Crockford: `I`/`L` read as 1, `O` as 0), applied a character at a time so
//  a half-typed code can show on the tiles. A code is 8 characters (F161) or 13 (every older code);
//  the row shows 8 tiles until a ninth character says it is an older one. The code is never logged.
//
import Foundation

enum TicketCode {
    static let shortLength = Session.InviteCode.shortLength
    static let longLength = Session.InviteCode.longLength

    /// The tiles' text for whatever was typed or pasted: uppercase, dashes and spaces dropped,
    /// anything outside the alphabet refused (no character added), at most 13.
    static func tiles(from raw: String) -> String {
        var out = ""
        for character in raw.uppercased() {
            guard out.count < longLength else { break }
            switch character {
            case " ", "-": continue
            case "I", "L": out.append("1")
            case "O": out.append("0")
            default:
                if Session.InviteCode.alphabet.contains(character) {
                    out.append(character)
                }
            }
        }
        return out
    }

    /// Whether these tiles could be a whole code: 8 or 13 characters.
    static func isWhole(_ tiles: String) -> Bool {
        Session.InviteCode.isWhole(tiles.count)
    }

    /// How many tiles the row shows for this many characters: 8, and 13 only once a ninth is there.
    static func slots(for count: Int) -> Int {
        count > shortLength ? longLength : shortLength
    }

    /// The sizes of the row's groups: 4 · 4, or 4 · 4 · 4 · 1 for an older code.
    static func groupSizes(slots: Int) -> [Int] {
        stride(from: 0, to: slots, by: 4).map { min(4, slots - $0) }
    }

    /// The tiles grouped as printed: `7KQ2 M9XD`, or `7KQ2 M9XD 4RTA B` for an older code.
    static func groups(of tiles: String) -> [String] {
        let characters = Array(tiles)
        return stride(from: 0, to: slots(for: characters.count), by: 4).map { start in
            guard start < characters.count else { return "" }
            return String(characters[start ..< min(start + 4, characters.count)])
        }
    }

    /// The code as VoiceOver should read it: characters spaced, never a word.
    static func spelled(_ tiles: String) -> String {
        tiles.map(String.init).joined(separator: " ")
    }

    /// The typing field's label: how far along, out of the row's length ("3 of 8", "9 of 13").
    static func progressLabel(_ tiles: String) -> String {
        "invitation code, \(tiles.count) of \(slots(for: tiles.count)) characters"
    }
}
