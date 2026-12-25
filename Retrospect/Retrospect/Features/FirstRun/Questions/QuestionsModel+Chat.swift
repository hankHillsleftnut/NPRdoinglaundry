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
    /// Questions whose newest answer was not kept: they are asked again, even when an earlier answer was.
    var unkept: Set<Flows.QuestionKey> = []
    /// Questions that had their smaller question: never a second one.
    var narrowed: Set<Flows.QuestionKey> = []
    /// The answer given before the smaller question; what is said next is added to it.
    var before: [Flows.QuestionKey: String] = [:]
    /// What Retro last asked for the question on screen: the question, or its smaller one. Said again after the app
    /// was left, and by "repeat that".
    var asking: String?
    /// The question whose typed answer Retro is replying to: nothing is sent for it until the reply has landed.
    var replying: Flows.QuestionKey?
    /// The app is not in front: a smaller question waits for the person to come back, with the mic closed.
    var away = false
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
        let words = heardText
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

    /// Something shows under the newest line: the reply being written, chips, the mic's or a failure's line, the way on.
    var hasLineUnderChat: Bool {
        isWritingReply || !quickAnswers.isEmpty || micRefused || canMoveOn || offline || lineOutsideChat != nil
    }

    /// The question on screen joins the chat, once each time it is put there.
    func showQuestionInChat() {
        guard chat != nil, let question, chat?.asked != question.key else { return }
        chat?.asked = question.key
        chat?.asking = question.text
        // asked afresh: what is said now is a whole new answer, unless words begun for its smaller question still wait
        if draft.isEmpty || draft == answers[question.key] {
            chat?.before[question.key] = nil
        }
        chat?.retro(question.text)
        if let typed = chat?.typedAhead, !typed.isEmpty {
            draft = draft.isEmpty ? typed : Self.restored(failed: draft, typed: typed)
        }
        chat?.typedAhead = ""
        voice?.prepare(Flows.FirstRunChat.spokenLines(for: [question.key]))
    }

    // MARK: - Answers

    /// The answer before the smaller question, as it leads the joined one.
    private func lead(on key: Key) -> String? {
        chat?.before[key].map { $0 + (VoiceRules.endsSentence([$0]) ? " " : ". ") }
    }

    /// What is kept for the question on screen: the answer before its smaller question, then `own`, the person's
    /// newest words. Only ever given words that are not joined yet.
    func joined(_ own: String) -> String {
        guard let key = question?.key, let lead = lead(on: key), !own.isEmpty else { return own }
        return lead + own
    }

    /// The person's newest words out of an answer `joined` made.
    func ownWords(_ joined: String, on key: Key) -> String {
        guard let lead = lead(on: key), joined.hasPrefix(lead) else { return joined }
        return String(joined.dropFirst(lead.count))
    }

    func noteAnswer(_ words: String, to key: Key) {
        let own = ownWords(words, on: key)
        chat?.person(own, answers: key)
        chat?.unkept.remove(key)
    }

    /// The answer was not kept: it leaves the chat, and its words go back to the field. Still on screen, that is the
    /// newest ones only; when the person has moved it is the whole answer, because coming back asks afresh.
    func takeBackAnswer(_ words: String, to key: Key, onScreen: Bool) -> String {
        chat?.takeBackAnswer(to: key)
        chat?.unkept.insert(key)
        guard !onScreen else { return ownWords(words, on: key) }
        chat?.before[key] = nil
        return words
    }

    /// In the chat a question whose newest answer was not kept is asked again, even when an earlier one was.
    var unkeptInChat: Set<Key> {
        guard let chat else { return [] }
        return failedKey.map { chat.unkept.union([$0]) } ?? chat.unkept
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
        chat?.asking = line
        heard = []
        carried = []
        if voiceOver {
            announce(line)
        } else if spoken, chat?.away == true {
            composer = .typing
            interrupted = true // asked when they come back
            step(.typed)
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
        chat?.replying = question.key
        defer { doneReplying(to: question.key) }
        let line = await Self.reflection(question: question.text, answer: words, from: data, clock: clock)
        // they went back meanwhile: the reply is to a question no longer on screen
        guard self.question?.key == question.key else { return false }
        let written = line != VoiceRules.fallbackReflection
        if written {
            chat?.retro(line)
            await letItBeRead(line)
            guard self.question?.key == question.key else { return false }
        }
        if endsPart, hasTyped {
            // they went on typing after the last question: there is no next one to hold the words, so the page stays
            // and they are added to this answer
            chat?.before[question.key] = words
            if !written {
                chat?.retro(Flows.FirstRunChat.goOn)
            }
            return true
        }
        carryTypedWordsOn()
        return false
    }

    /// Words typed meanwhile go with the person to the next question.
    private func carryTypedWordsOn() {
        chat?.typedAhead = hasTyped ? draft : ""
        draft = ""
    }

    private func doneReplying(to key: Key) {
        if chat?.replying == key {
            chat?.replying = nil
        }
    }

    /// The field holds words, not only spaces.
    private var hasTyped: Bool {
        !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Everything on this page is answered and the field is empty, but the page is still here: they began to add
    /// something, or came back to look, and cleared it. The page offers the way on, so it is never a dead end.
    var canMoveOn: Bool {
        chat != nil && isOnScreen && endsPart && !hasTyped && composer == .typing && !isReplying && !isSending && !isFinished
    }

    func moveOn() async {
        guard canMoveOn, let key = question?.key else { return }
        await advance(from: key)
    }

    /// Every question on this page is answered: the page leaves next.
    private var endsPart: Bool {
        Self.firstUnanswered(questions, answered: answered) == nil
    }

    /// VoiceOver says a typed answer's reply; the page's last line stays long enough to be read before the page leaves.
    private func letItBeRead(_ line: String) async {
        if voiceOver {
            await say(line)
        } else if endsPart {
            try? await Self.pause(VoiceTiming.reading(line), on: clock)
        }
    }

    /// A typed answer is being replied to: its question takes nothing more until the reply has landed.
    var isReplying: Bool {
        guard let replying = chat?.replying else { return false }
        return replying == question?.key
    }

    /// The reply is still being written ("thinking…"), not yet on the page.
    var isWritingReply: Bool {
        isReplying && chat?.lines.last?.speaker == .person
    }

    /// The composer's mic. While a typed answer is being replied to it means "I'll say the next one": what is said
    /// now has no question to go to, so the ear opens with the next question.
    func tapMic() {
        if isReplying {
            prefersTyping = false
        } else {
            talkInstead()
        }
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
        guard chat != nil, let question, !isSending, !isFinished, !isReplying else {
            await send(text)
            return
        }
        switch reading.intent {
        case .answer, .dontKnow, .holdOn:
            await send(text)
        case .repeatQuestion:
            noteCommand(reading)
            replyToCommand(chat?.asking ?? question.text)
        case .askedBack:
            noteCommand(reading)
            replyToCommand(askedBackLine)
        case .skip:
            noteCommand(reading)
            await skipTyped(question.key)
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

    private func skipTyped(_ key: Key) async {
        draft = ""
        chat?.retro(VoiceRules.skipLine)
        skippedKeys.insert(key)
        chat?.replying = key
        await letItBeRead(VoiceRules.skipLine)
        doneReplying(to: key)
        guard question?.key == key else { return }
        if endsPart, hasTyped {
            // they changed their mind and began to answer it: there is no next question to hold the words
            skippedKeys.remove(key)
            return
        }
        carryTypedWordsOn()
        await advance(from: key)
    }

    /// Spoken "go back" on the first question: Retro says so and listens again. False when the page is not a chat.
    func sayNothingBefore() -> Bool {
        guard chat != nil else { return false }
        heard = []
        carried = []
        step(.askAgain)
        chat?.retro(Flows.FirstRunChat.nothingBefore)
        ask(Flows.FirstRunChat.nothingBefore)
        return true
    }

    private func replyToCommand(_ line: String) {
        draft = ""
        chat?.retro(line)
        if voiceOver {
            announce(line)
        }
    }
}
