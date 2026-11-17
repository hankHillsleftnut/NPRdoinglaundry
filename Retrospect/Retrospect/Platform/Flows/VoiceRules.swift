//
//  VoiceRules.swift
//  WK.onboarding-voice: what onboarding's ear makes of the words it hears, as plain rules on the transcript
//  (scopes/WK.onboarding-voice.md, "What people do"). Every phrase list and every line Retro says on its own is
//  here, so the founder tunes them in one place; the timings they pick are `VoiceTiming`. Pure: nothing here
//  logs, and nothing keeps the words.
//
import Foundation

enum VoiceRules {
    /// What an utterance asks for.
    enum Intent: Equatable, Sendable {
        /// Words to send as the answer.
        case answer
        /// "i don't know": a real answer, sent as said, reflected gently.
        case dontKnow
        /// Only "wait" / "hold on": nothing to send yet.
        case holdOn
        /// "can you repeat that?"
        case repeatQuestion
        /// "skip", "i don't want to answer"
        case skip
        /// "go back", "change my last answer"
        case goBack
        /// A question back to Retro ("why do you ask?").
        case askedBack
    }

    /// One utterance, read: what it asks for, and the answer to send (without a trailing "that's it").
    struct Reading: Equatable, Sendable {
        let intent: Intent
        let answer: String
        /// The person ended it themselves ("…, that's it").
        let finishedEarly: Bool
    }

    // MARK: - The lines Retro says on its own

    /// When the reflection door fails or is slow (founder: the conversation never stalls).
    static let fallbackReflection = "got it. thank you."
    static let skipLine = "okay, let's skip that one."
    static let nudgeLine = "take your time."
    static let askedBackLine = "good question. whatever comes to mind is the right answer."
    static let tooLongLine = "that's a bit long for one answer. could you trim it a little?"
    static let micOffLine = "the mic is off for retrospect. turn it on in settings to talk."
    /// VoiceOver's cue before the page moves on by itself (A5).
    static let voiceOverCue = "got it."
    /// F371: said at once, only when the reflection is slow, so the person is never left in silence.
    static let acknowledgeLine = "mm."
    /// F338: every line Retro says on its own, fetched ahead with the questions so each starts at once.
    static let spokenLines = [acknowledgeLine, fallbackReflection, skipLine, nudgeLine, askedBackLine, tooLongLine]

    // MARK: - Phrase lists (lowercase, without punctuation; curly apostrophes are straightened first)

    /// Sounds people make while they think.
    static let fillers: Set<String> = ["um", "umm", "uh", "uhh", "er", "erm", "hmm", "hm", "mm", "mhm", "ah", "eh"]
    /// A sentence that stops on one of these isn't finished.
    static let unfinishedEnds: Set<String> = [
        "and", "but", "so", "because", "cause", "or", "the", "a", "an", "to", "of", "with", "i", "my", "like", "that",
        "which", "if", "when", "then", "is", "was", "are", "in", "on", "for", "at", "about", "maybe", "also", "just",
    ]
    /// Of those, the words that cannot end a sentence whatever the recogniser's punctuation says.
    static let danglingEnds: Set<String> = ["and", "but", "so", "because", "cause", "or", "the", "a", "an", "to", "of", "with", "my", "if", "when", "which"]
    /// Self-corrections: what comes after the last one is what they meant.
    static let corrections: [[String]] = [
        ["actually", "no"], ["no", "wait"], ["i", "mean"], ["scratch", "that"], ["let", "me", "start", "again"],
        ["start", "over"], ["sorry"], ["actually"],
    ]
    /// "Give me a moment".
    static let holdOns: [[String]] = [
        ["wait"], ["hold", "on"], ["hang", "on"], ["one", "sec"], ["one", "second"], ["just", "a", "sec"], ["just", "a", "second"],
        ["give", "me", "a", "sec"], ["give", "me", "a", "second"], ["let", "me", "think"], ["give", "me", "a", "moment"],
    ]
    /// The person ends the answer themselves, at its end ("…, that's it"). Several words each: a lone "done" may be
    /// part of the answer ("the work is done").
    static let doneMarkers: [[String]] = [
        ["that's", "it"], ["that's", "all"], ["i'm", "done"], ["i'm", "finished"], ["that's", "my", "answer"],
    ]
    /// Said alone, these end a turn that has nothing new to send.
    static let doneAlone: Set<String> = ["done", "finished", "that's it", "that's all", "i'm done", "i'm finished", "that's my answer"]
    static let repeats: Set<String> = [
        "repeat", "repeat that", "can you repeat that", "could you repeat that", "repeat the question", "say that again",
        "can you say that again", "could you say that again", "what was the question", "what was that", "what did you say",
        "come again", "pardon", "sorry what", "what",
    ]
    static let skips: Set<String> = [
        "skip", "skip it", "skip this", "skip this one", "skip that", "skip that one", "next", "next question", "pass",
        "i'll pass", "i don't want to answer", "i don't want to answer that", "i don't want to answer this",
        "i'd rather not", "i'd rather not say", "i'd rather not answer", "rather not say", "no comment",
    ]
    static let backs: Set<String> = [
        "go back", "back", "previous question", "go to the previous question", "the last question", "undo",
        "change my last answer", "i want to change my last answer", "can i change my last answer", "change my answer",
    ]
    static let dontKnows: Set<String> = [
        "i don't know", "i dont know", "dunno", "no idea", "i have no idea", "not sure", "i'm not sure", "i don't really know",
        "no clue", "i'm not really sure",
    ]
    /// A question back to Retro starts with one of these.
    static let askBackStarts: [[String]] = [
        ["why", "do", "you"], ["why", "are", "you"], ["what", "do", "you", "mean"], ["what", "does", "that", "mean"],
        ["can", "you", "explain"], ["how", "do", "you"], ["who", "are", "you"], ["what", "should", "i"], ["do", "you", "mean"],
    ]
    /// Said before or after a command without changing it ("okay, skip", "go back please").
    static let softeners: Set<String> = ["okay", "ok", "so", "well", "oh", "yeah", "hey", "retro", "please", "sorry", "um", "uh"]
    /// The longest question back that is still taken as one.
    static let askBackMostWords = 12
    /// The door's limit for one answer (contract 01 §4), in UTF-16 units after trimming.
    static let longestAnswer = 8000

    // MARK: - Reading

    /// The utterance's words as plain tokens: lowercase, straight apostrophes, outer punctuation trimmed. One per
    /// whitespace-separated word, in order (an empty token stands for punctuation alone).
    static func tokens(_ words: [String]) -> [String] {
        raw(words).map(token)
    }

    private static func raw(_ words: [String]) -> [String] {
        words.joined(separator: " ").split(whereSeparator: \.isWhitespace).map(String.init)
    }

    private static func token(_ word: String) -> String {
        word.lowercased()
            .replacingOccurrences(of: "\u{2019}", with: "'")
            .trimmingCharacters(in: CharacterSet.punctuationCharacters.subtracting(CharacterSet(charactersIn: "'")))
            .trimmingCharacters(in: CharacterSet(charactersIn: "'"))
    }

    /// What the utterance asks for, and the answer to send.
    static func read(_ words: [String]) -> Reading {
        let rawWords = raw(words)
        let all = rawWords.map(token)
        var kept = all.count
        var finishedEarly = false
        // a trailing "that's it" ends the answer and is not part of it
        let spoken = all.filter { !$0.isEmpty && !fillers.contains($0) }
        if doneAlone.contains(spoken.joined(separator: " ")) {
            // "that's it" alone: they're finished, with nothing new to send
            return Reading(intent: .answer, answer: "", finishedEarly: true)
        }
        if let marker = doneMarkers.first(where: { spoken.count > $0.count && spoken.suffix($0.count).elementsEqual($0) }) {
            finishedEarly = true
            var dropped = 0
            while kept > 0, dropped < marker.count {
                kept -= 1
                if !all[kept].isEmpty, !fillers.contains(all[kept]) {
                    dropped += 1
                }
            }
        }
        let answer = rawWords.prefix(kept).joined(separator: " ")
            .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ",;:-")))
        let phrase = commandPhrase(Array(all.prefix(kept)))
        // "no, go back": a leading "no" may be part of the command or of the phrase ("no idea")
        let phrases = phrase.hasPrefix("no ") ? [phrase, String(phrase.dropFirst(3))] : [phrase]
        let intent: Intent = spoken.isEmpty ? .answer : commandIntent(of: phrases, spoken: spoken, rawLast: rawWords.last)
        return Reading(intent: intent, answer: answer, finishedEarly: finishedEarly)
    }

    /// What a non-empty utterance asks for, by its command phrase (with and without a leading "no").
    private static func commandIntent(of phrases: [String], spoken: [String], rawLast: String?) -> Intent {
        if phrases.contains(where: repeats.contains) {
            return .repeatQuestion
        }
        if phrases.contains(where: skips.contains) {
            return .skip
        }
        if phrases.contains(where: backs.contains) {
            return .goBack
        }
        if isOnlyHoldOn(spoken) {
            return .holdOn
        }
        if phrases.contains(where: dontKnows.contains) {
            return .dontKnow
        }
        return phrases.first.map { isAskedBack($0, rawLast: rawLast) } == true ? .askedBack : .answer
    }

    /// The utterance as a command would be said: after the last correction, without fillers or softeners at
    /// either end ("um, okay, no wait, go back please" → "go back").
    static func commandPhrase(_ tokens: [String]) -> String {
        var words = tokens.filter { !$0.isEmpty && !fillers.contains($0) }
        if let cut = lastCorrectionEnd(words) {
            words = Array(words[cut...])
        }
        while let first = words.first, softeners.contains(first) || holdOns.contains([first]) {
            words.removeFirst()
        }
        while let last = words.last, softeners.contains(last) || last == "thanks" {
            words.removeLast()
        }
        return words.joined(separator: " ")
    }

    /// Where the words after the last correction start, if there is one ("i live in paris, actually no, london").
    static func lastCorrectionEnd(_ words: [String]) -> Int? {
        var found: Int?
        for start in words.indices {
            for marker in corrections where words[start...].starts(with: marker) {
                let end = start + marker.count
                found = max(found ?? end, end)
            }
        }
        return found
    }

    /// Nothing but "wait" / "hold on" (and softeners): at least one hold-on, and no other words.
    private static func isOnlyHoldOn(_ words: [String]) -> Bool {
        var rest = words.drop { softeners.contains($0) }
        var held = false
        while let marker = holdOns.first(where: { rest.starts(with: $0) }) {
            held = true
            rest = rest.dropFirst(marker.count).drop { softeners.contains($0) }
        }
        return held && rest.isEmpty
    }

    private static func isAskedBack(_ phrase: String, rawLast: String?) -> Bool {
        let words = phrase.split(separator: " ").map(String.init)
        guard !words.isEmpty, words.count <= askBackMostWords else { return false }
        if askBackStarts.contains(where: { words.starts(with: $0) }) {
            return true
        }
        let asked = rawLast?.hasSuffix("?") == true
        return asked && (words.contains("you") || words.contains("your"))
    }

    // MARK: - Timing

    /// How long a quiet after these words must last before the answer is accepted.
    static func quiet(after words: [String]) -> Duration {
        let all = tokens(words)
        let spoken = all.filter { !$0.isEmpty && !fillers.contains($0) }
        guard !spoken.isEmpty else { return VoiceTiming.graceAfterUnfinished }
        let reading = read(words)
        switch reading.intent {
        case .repeatQuestion, .skip, .goBack, .askedBack:
            return VoiceTiming.commandQuiet
        case .holdOn:
            return VoiceTiming.graceAfterHoldOn
        case .answer, .dontKnow:
            break
        }
        if reading.finishedEarly {
            return VoiceTiming.commandQuiet
        }
        if endsOnHoldOn(spoken) {
            return VoiceTiming.graceAfterHoldOn
        }
        if isUnfinished(words) {
            return VoiceTiming.graceAfterUnfinished
        }
        return endsSentence(words) ? VoiceTiming.acceptAfterQuiet : VoiceTiming.acceptAfterOpen
    }

    /// The recogniser closed the sentence: the last word carries a full stop, a question mark or an exclamation mark.
    static func endsSentence(_ words: [String]) -> Bool {
        guard let last = raw(words).last?.trimmingCharacters(in: CharacterSet(charactersIn: "\"'\u{2019}\u{201D})")) else { return false }
        return last.hasSuffix(".") || last.hasSuffix("?") || last.hasSuffix("!")
    }

    /// The words stop mid-thought: on a filler, a joining word, a correction, or a comma or dash.
    static func isUnfinished(_ words: [String]) -> Bool {
        let rawWords = raw(words)
        guard let lastRaw = rawWords.last else { return false }
        if lastRaw.hasSuffix(",") || lastRaw.hasSuffix("-") || lastRaw.hasSuffix("\u{2014}") || lastRaw.hasSuffix("…") || lastRaw.hasSuffix("...") {
            return true
        }
        let all = rawWords.map(token).filter { !$0.isEmpty }
        guard let last = all.last else { return false }
        if fillers.contains(last) {
            return true
        }
        // F371: a sentence the recogniser closed ("slower than i'd like.", "what i care about.") is finished even
        // when its last word could also start more; only a word that cannot end a sentence still holds it open
        if unfinishedEnds.contains(last), !endsSentence(words) || danglingEnds.contains(last) {
            return true
        }
        return corrections.contains { all.count >= $0.count && all.suffix($0.count).elementsEqual($0) }
    }

    private static func endsOnHoldOn(_ words: [String]) -> Bool {
        holdOns.contains { words.count >= $0.count && words.suffix($0.count).elementsEqual($0) }
    }

    // MARK: - Echo and length

    /// The heard words without Retro's own voice at their start: a run of 2 or more words that appears, in order
    /// and together, in what Retro just said is its echo, and is dropped. One shared word is kept (it may be theirs).
    static func withoutEcho(_ heard: [String], of said: [String]) -> [String] {
        let words = raw(heard)
        let saidTokens = said.flatMap { tokens([$0]) }.filter { !$0.isEmpty }
        let heardTokens = words.map(token)
        guard !saidTokens.isEmpty else { return words }
        var longest = 0
        for start in saidTokens.indices {
            var length = 0
            while length < heardTokens.count, start + length < saidTokens.count, heardTokens[length] == saidTokens[start + length] {
                length += 1
            }
            longest = max(longest, length)
        }
        return longest >= 2 ? Array(words.dropFirst(longest)) : words
    }

    /// Over the door's limit: Retro says so, and the words wait in the field (O7).
    static func isTooLong(_ answer: String) -> Bool {
        answer.trimmingCharacters(in: .whitespacesAndNewlines).utf16.count > longestAnswer
    }
}
