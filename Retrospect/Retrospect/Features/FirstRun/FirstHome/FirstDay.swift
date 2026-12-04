//
//  FirstDay.swift
//  FH.home, ON-13 first home (Paper p-J-0 1FI8-0): what the journal shows on the person's first day,
//  as plain values the page draws. The name comes from the account (Apple or Google sign-in) and
//  nowhere else: never from an onboarding answer (founder, 5 Nov). The card says what Retro has
//  learned (the You tab's understanding), never the person's answers back to them. Nothing here
//  logs: the words are the person's own.
//
import Foundation
import Observation

/// What first home says about the person: their name, from the account only (never from an answer).
struct SetupRecap: Equatable {
    /// "sam"; nil when the account has no usable name (the welcome then says "welcome.").
    let name: String?

    /// Paper's sample name, for the 1:1 still.
    static let paper = SetupRecap(name: "sam")

    /// The recap from the account's first name (Apple or Google sign-in), lowercased as the app writes.
    /// Blank, missing, or not a name (an Apple private relay address or id: an "@", a digit, no letters): no
    /// name, so the welcome says "welcome." and never borrows a word from anywhere else.
    static func make(accountName: String?) -> SetupRecap {
        SetupRecap(name: name(fromAccount: accountName))
    }

    /// The account's first name as the welcome shows it, or nil when there isn't a usable one.
    static func name(fromAccount accountName: String?) -> String? {
        let trimmed = accountName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !trimmed.isEmpty,
              trimmed.contains(where: \.isLetter),
              !trimmed.contains(where: { $0 == "@" || $0.isNumber }) else { return nil }
        return trimmed.lowercased(with: .current)
    }
}

/// What Retro has learned so far, read from the You tab's understanding (`GET /v2/you/understanding`),
/// as the first home card lists it. Empty until it loads, and left empty when it can't be read.
@Observable
final class FirstDayLearned {
    struct Area: Equatable, Identifiable {
        let title: String
        let lines: [String]
        var id: String {
            title
        }
    }

    private(set) var areas: [Area] = []
    /// F331: the welcome card has made its entrance (it plays once; this object lives as long as first home does).
    @ObservationIgnored var welcomed = false

    func set(_ known: Flows.WhatIKnow?) {
        areas = Self.areas(from: known)
    }

    /// The letter's one heading on the card.
    static let letterTitle = "who you are"

    /// The areas that hold answers, each answer as one line; quiet areas are left out.
    /// F345 (B54): when the brain sent its welcome letter, the card shows that and nothing else (one short letter,
    /// written once from everything); a server that sends none keeps the areas, condensed on the phone as before.
    static func areas(from known: Flows.WhatIKnow?) -> [Area] {
        if let letter = known?.letter, !letter.isEmpty {
            return [Area(title: letterTitle, lines: letter)]
        }
        return (known?.areas ?? []).compactMap { area in
            let lines = area.answers.map(\.answer)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            return lines.isEmpty ? nil : Area(title: area.title, lines: lines)
        }
    }
}

#if DEBUG
extension FirstDayLearned {
    /// Sample areas for the launcher and previews (the live card reads the You tab's understanding).
    convenience init(sample areas: [Area]) {
        self.init()
        self.areas = areas
    }
}
#endif

/// Everything first home adds to the journal page.
struct FirstDay {
    let recap: SetupRecap
    /// "the week you started · 2 min" (Paper 1FJN-0, verbatim: FH-Q3 A).
    var cardLine = FirstDay.paperCardLine
    /// Pop the card once (the first time a person sees first home).
    var celebrate = false
    /// The card plays the first episode (the host opens the player sheet).
    var play: () -> Void = {}
    /// What Retro learned, filled in by the host once it is read.
    var learned = FirstDayLearned()
    /// Tapping the learned card opens the You tab (nil outside the shell: the card is plain).
    var openYou: (() -> Void)?

    static let cardTitle = "your first episode is ready"
    static let paperCardLine = "the week you started · 2 min"
    static let welcomeLine = "this is your journal. say anything, any time; i'll keep it and find the threads."
    static let recapTitle = "here's what we learned about you"

    /// "welcome, sam." (1FJJ-0); "welcome." without a name.
    static func welcome(name: String?) -> String {
        name.map { "welcome, \($0)." } ?? "welcome."
    }
}

/// F345 (founder, 16 Nov: "the welcome card should be like a little letter that we've written to the user ... it has
/// duplicates ... too much text ... a little like two paragraph, like a little essay"): what the card shows of what
/// Retro learned is a short letter. Paragraphs that say the same thing again are dropped before they are shown (the
/// brain is being changed to write one condensed letter; this is the phone's own guard), a sentence already said is
/// never said twice, and the letter is about two paragraphs: the first two that say something new. The rest is on
/// the You tab, which the card opens.
/// F348 (founder, on the phone: "you shouldn't be able to scroll inside the welcome card ... it should just extend
/// all the way down"): the card never scrolls inside. It is as tall as its letter and the journal page scrolls.
enum FirstDayLetter {
    /// About two paragraphs: the most the letter shows.
    static let maxParagraphs = 2 // literal-ok: the founder's "two paragraph" letter
    /// This much of a paragraph's words were in an earlier one: it is the same thing again.
    static let sameShare = 0.6 // literal-ok: more than half the words in common
    /// Words shorter than this carry no meaning to compare ("the", "you", "and").
    static let wordLength = 4 // literal-ok: letters

    /// The words a paragraph is compared by: lowercased, letters only, the short ones left out.
    static func words(_ text: String) -> Set<String> {
        Set(text.lowercased().split { !$0.isLetter && $0 != "'" }.map(String.init).filter { $0.count >= wordLength })
    }

    /// How much of what `later` says `earlier` has already said: the share of the later paragraph's words that are
    /// in the earlier one, 0...1. (Measured on the later one, so a paragraph that repeats a short earlier one and
    /// then adds something new is kept; its repeated sentences go separately.)
    static func overlap(_ earlier: String, _ later: String) -> Double {
        let said = words(earlier), new = words(later)
        return new.isEmpty ? 0 : Double(said.intersection(new).count) / Double(new.count)
    }

    /// A sentence as it is compared: lowercased, its spaces and punctuation gone.
    static func plain(_ sentence: String) -> String {
        sentence.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    /// `paragraph` without the sentences in `said`; adds the ones it keeps to `said`.
    static func withoutRepeats(_ paragraph: String, said: inout Set<String>) -> String {
        var sentences: [String] = []
        paragraph.enumerateSubstrings(in: paragraph.startIndex..., options: .bySentences) { sentence, _, _, _ in
            if let sentence {
                sentences.append(sentence)
            }
        }
        var kept: [String] = []
        for sentence in sentences {
            let key = plain(sentence)
            if !key.isEmpty, said.insert(key).inserted {
                kept.append(sentence.trimmingCharacters(in: .whitespacesAndNewlines))
            }
        }
        return kept.joined(separator: " ")
    }

    /// The letter: the areas in order, each line once, up to `maxParagraphs` of them. A line that repeats an earlier
    /// one (exactly, or mostly the same words) is dropped, repeated sentences are dropped from the lines that stay,
    /// and an area with nothing left goes.
    static func condensed(_ areas: [FirstDayLearned.Area]) -> [FirstDayLearned.Area] {
        var shown: [String] = []
        var said: Set<String> = []
        return areas.compactMap { area in
            let lines = area.lines.compactMap { line -> String? in
                guard shown.count < maxParagraphs, !shown.contains(where: { overlap($0, line) >= sameShare }) else { return nil }
                let fresh = withoutRepeats(line, said: &said)
                guard !fresh.isEmpty else { return nil }
                shown.append(line)
                return fresh
            }
            return lines.isEmpty ? nil : FirstDayLearned.Area(title: area.title, lines: lines)
        }
    }
}

extension FirstDay {
    /// F345: what the journal's box types to itself on the first day when the welcome card leaves no room for the
    /// arrow, one after another ("start journaling here", then what you might say).
    static let prompts = [
        "start journaling here",
        "tell us what you're thinking about",
        "what happened today?",
        "say it the way you'd say it out loud",
        "anything on your mind works",
    ]
}

/// F658 (founder, 4 Dec: "journaling is not supposed to be an empty state. It's supposed to invite the user to say
/// something or track what's already being said … just use the welcome card that we have from the onboarding … here's
/// what we notice … Or ask them a question about something that they're currently going through"): on any day the
/// journal has nothing yet, the onboarding's welcome card stands in its place. With what Retro has noticed it shows
/// that; with nothing yet it asks one question about what the person is going through.
@Observable
final class JournalWelcome {
    /// "sam"; nil without a usable name ("welcome."). Read by the host after the page may be up.
    var name: String?
    /// What Retro knows (the You tab's understanding), read by the host.
    let learned: FirstDayLearned
    /// Tapping the card opens You (nil outside the shell).
    @ObservationIgnored var openYou: (() -> Void)?

    init(name: String? = nil, learned: FirstDayLearned, openYou: (() -> Void)? = nil) {
        self.name = name
        self.learned = learned
        self.openYou = openYou
    }

    static let noticeHeader = "here's what we notice"
    static let questionHeader = "a question for today"
    static let noticeLine = "this is your journal. say anything, any time; i'll keep it and find the threads."
    static let question = "what's been taking up most of your head lately? start anywhere, i'll keep it and find the threads."

    var header: String {
        learned.areas.isEmpty ? Self.questionHeader : Self.noticeHeader
    }

    var line: String {
        learned.areas.isEmpty ? Self.question : Self.noticeLine
    }
}
