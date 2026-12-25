//
//  QuestionsModel+Chat.swift
//  O.chat: the questions as one running chat, behind `Flows.chatInFirstRun`. The turns, the ear, the timings, the
//  saving and the resume are the questions model's own and are not changed here. This file keeps the lines in the
//  order they were said and adds three things a conversation needs:
//    1. a very short answer gets one smaller question, once, and both answers are kept together as one;
//    2. "why do you ask?" gets the reason for that question;
//    3. "skip", "go back", "repeat that" and "why do you ask?" work typed as well as spoken.
//  With `chat` nil every function here does nothing, so the page without the switch is the page as it was.
//  Nothing here is stored or logged: the lines live as long as the page, and are rebuilt from the kept answers.
//
import Foundation

/// The conversation so far, in the order it was said.
struct QuestionsChat {
    struct Line: Identifiable, Equatable {
        enum Speaker: Equatable {
            case retro, person
        }

        let id: Int
        let speaker: Speaker
        var text: String
        /// The question a person's line answers; nil for Retro's lines and for commands ("skip").
        var answers: Flows.QuestionKey?
    }

    private(set) var lines: [Line] = []
    /// The id the next line gets. The words being heard are shown under it, so they become that line in place.
    private(set) var nextID = 0
    /// The question last put on screen, so coming back to the page never asks it twice.
    var asked: Flows.QuestionKey?
    /// Questions that had their smaller question: never a second one.
    var narrowed: Set<Flows.QuestionKey> = []
    /// The answer given before the smaller question; what is said next is added to it.
    var before: [Flows.QuestionKey: String] = [:]
    /// Retro's reply to a typed answer is being written.
    var replying = false
    /// Words typed while that reply was being written: they wait in the field for the next question.
    var typedAhead = ""

    mutating func retro(_ text: String) {
        add(.retro, text)
    }

    /// The person's words. An answer carried on before Retro replied takes the place of its first half.
    mutating func person(_ text: String, answers key: Flows.QuestionKey?) {
        if let key, let last = lines.indices.last, lines[last].answers == key {
            lines[last].text = text
        } else {
            add(.person, text, answers: key)
        }
    }

    /// The last answer was not kept: its words go back to the field, so they leave the chat.
    mutating func takeBackAnswer(to key: Flows.QuestionKey) {
        if let at = lines.lastIndex(where: { $0.answers == key }) {
            lines.remove(at: at)
        }
    }

    private mutating func add(_ speaker: Line.Speaker, _ text: String, answers key: Flows.QuestionKey? = nil) {
        lines.append(Line(id: nextID, speaker: speaker, text: text, answers: key))
        nextID += 1
    }
}

extension QuestionsModel {
    /// Makes the page a chat: the questions already answered come first, with their words.
    func startChat() {
        var chat = QuestionsChat()
        for earlier in Self.asked(data.questions) where earlier.key != question?.key {
            guard let words = answers[earlier.key] else { continue }
            chat.retro(earlier.text)
            chat.person(words, answers: earlier.key)
        }
        self.chat = chat
    }

    /// Every line, and the words being heard now as the person's newest one.
    var chatLines: [QuestionsChat.Line] {
        guard let chat else { return [] }
        var lines = chat.lines
        guard composer == .listening, !heard.isEmpty, let key = question?.key else { return lines }
        let words = ownWords(heardText, on: key)
        if let last = lines.indices.last, lines[last].answers == key {
            lines[last].text = words
        } else {
            lines.append(.init(id: chat.nextID, speaker: .person, text: words, answers: key))
        }
        return lines
    }

    /// Whether `line` is still on its way: being heard, or being kept.
    func isPending(_ line: QuestionsChat.Line) -> Bool {
        line.answers != nil && line.id == chatLines.last?.id && (isSending || (composer == .listening && !heard.isEmpty))
    }

    /// F338's silent line, unless the chat already shows it as Retro's.
    var lineOutsideChat: String? {
        silentLine.flatMap { line in chat?.lines.last { $0.speaker == .retro }?.text == line ? nil : line }
    }

    /// The question on screen joins the chat, once each time it is put there.
    func showQuestionInChat() {
        guard chat != nil, let question, chat?.asked != question.key else { return }
        chat?.asked = question.key
        // asked afresh: what is said now is a whole new answer
        chat?.before[question.key] = nil
        chat?.retro(question.text)
        if let typed = chat?.typedAhead, !typed.isEmpty {
            draft = draft.isEmpty ? typed : Self.restored(failed: draft, typed: typed)
        }
        chat?.typedAhead = ""
        voice?.prepare(Flows.FirstRunChat.spokenLines(for: [question.key]))
    }

    // MARK: - Answers

    /// What is kept for the question on screen: the answer before its smaller question, then `words`.
    func joined(_ words: String) -> String {
        guard let key = question?.key, let before = chat?.before[key], !words.isEmpty, !words.hasPrefix(before) else { return words }
        return before + (VoiceRules.endsSentence([before]) ? " " : ". ") + words
    }

    /// `words` without the part said before the smaller question.
    func ownWords(_ words: String, on key: Key) -> String {
        guard let before = chat?.before[key], words.hasPrefix(before) else { return words }
        let own = words.dropFirst(before.count).drop { $0.isWhitespace || $0.isPunctuation }
        return own.isEmpty ? words : String(own)
    }

    func noteAnswer(_ words: String, to key: Key) {
        chat?.person(ownWords(words, on: key), answers: key)
    }

    /// The answer was not kept: it leaves the chat, and the words for the field are the person's newest ones only.
    func takeBackAnswer(_ words: String, to key: Key) -> String {
        chat?.takeBackAnswer(to: key)
        return ownWords(words, on: key)
    }

    /// The one smaller question this answer earns, or nil.
    func smallerQuestion(after words: String, on key: Key) -> String? {
        guard let chat, !chat.narrowed.contains(key) else { return nil }
        return Flows.FirstRunChat.smallerQuestion(after: words, to: key)
    }

    /// Asks it. The same question is still being answered: what comes next is added to `words`.
    func askSmaller(_ line: String, after words: String, on key: Key, spoken: Bool) {
        chat?.narrowed.insert(key)
        chat?.before[key] = words.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        chat?.retro(line)
        heard = []
        carried = []
        if voiceOver {
            announce(line)
        } else if spoken {
            ask(line)
        }
    }

    /// Retro's reply to a typed answer: shown, not said (the person chose to type). Returns true when it is a
    /// smaller question, so the page stays where it is. When no line could be written the next question is reply enough.
    func replyInChat(to words: String, question: Flows.FirstRunQuestion) async -> Bool {
        if let smaller = smallerQuestion(after: words, on: question.key) {
            askSmaller(smaller, after: words, on: question.key, spoken: false)
            return true
        }
        chat?.replying = true
        let line = await Self.reflection(question: question.text, answer: words, from: data, clock: clock)
        chat?.replying = false
        // they went back meanwhile: the reply is to a question no longer on screen
        guard self.question?.key == question.key else { return false }
        if line != VoiceRules.fallbackReflection {
            chat?.retro(line)
            if voiceOver {
                await say(line)
            }
        }
        chat?.typedAhead = draft
        draft = ""
        return false
    }

    // MARK: - Commands

    /// Retro's answer to "why do you ask?": the reason for this question in the chat, the one line everywhere else.
    var askedBackLine: String {
        guard chat != nil, let key = question?.key else { return VoiceRules.askedBackLine }
        return Flows.FirstRunChat.reasons[key] ?? VoiceRules.askedBackLine
    }

    /// A spoken command joins the chat as the person's words ("hold on" doesn't: nothing was asked for).
    func noteCommand(_ reading: VoiceRules.Reading) {
        switch reading.intent {
        case .answer, .dontKnow, .holdOn: break
        case .repeatQuestion, .skip, .goBack, .askedBack: chat?.person(reading.answer, answers: nil)
        }
    }

    /// The composer's send. In the chat a typed command is done, as a spoken one is; anything else is the answer.
    func sendTyped(_ text: String) async {
        let reading = VoiceRules.read([text])
        guard chat != nil, let question, !isSending, !isFinished, chat?.replying != true else {
            await send(text)
            return
        }
        switch reading.intent {
        case .answer, .dontKnow, .holdOn:
            await send(text)
        case .repeatQuestion:
            noteCommand(reading)
            replyToCommand(question.text)
        case .askedBack:
            noteCommand(reading)
            replyToCommand(askedBackLine)
        case .skip:
            noteCommand(reading)
            replyToCommand(VoiceRules.skipLine)
            skippedKeys.insert(question.key)
            await advance(from: question.key)
        case .goBack:
            noteCommand(reading)
            if canGoBack {
                draft = ""
                back()
            } else {
                replyToCommand(Flows.FirstRunChat.nothingBefore)
            }
        }
    }

    private func replyToCommand(_ line: String) {
        draft = ""
        chat?.retro(line)
        if voiceOver {
            announce(line)
        }
    }
}
