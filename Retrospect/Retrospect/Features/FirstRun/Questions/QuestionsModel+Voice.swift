//
//  QuestionsModel+Voice.swift
//  WK.onboarding-voice (founder, 12 Nov): the questions as a conversation. Retro asks each question out loud; the
//  ear accepts the answer after the quiet its words earn (`VoiceRules.quiet(after:)`); Retro says a short reflection
//  back (the reflect door, or its own line after `VoiceTiming.reflectTimeout`), then asks the next. Commands in the
//  words are done, never sent. Without a voice on the seam (the sample, most tests) the turns are the same, silently.
//  F339 (founder, 16 Nov: "the mic should be off when the app is talking"): the ear is CLOSED whenever Retro speaks
//  (a question, a reflection, "take your time.") and opens `VoiceTiming.earOpensAfterVoice` after its voice ends, so
//  Retro's own voice is never transcribed as the answer. Cutting in is a tap on the bar, not talking over it.
//  F338: the voice is the server's real one; a line with no audio is shown silently (`silentLine`), never spoken by
//  the phone. scopes/WK.onboarding-voice.md.
//
import Foundation

extension QuestionsModel {
    /// Retro's voice, unless VoiceOver is talking (its lines become announcements then).
    var voice: (any Platform.Speech.Speaking)? {
        voiceOver ? nil : data.voice
    }

    /// Retro has the floor: the composer shows "retro is speaking…" and a tap cuts in. Not while a line is shown
    /// silently (F338): nothing is being said then.
    var retroSpeaks: Bool {
        voice != nil && silentLine == nil && (phase == .questionSpeaking || phase == .reflecting || nudging)
    }

    /// The live voice level for the waveform, 0...1 (nil: the bars rest).
    var level: Double? {
        composer == .listening ? ear?.level : nil
    }

    /// Ends the answer now. The onboarding page has no Done button any more: the ear itself ends it after
    /// its quiet (F47, `VoiceRules.quiet(after:)`); this stays for the model's own tests and callers.
    func finishListening() {
        guard composer == .listening else { return }
        ear?.finish()
    }

    func step(_ event: VoiceTurn.Event) {
        phase = VoiceTurn.next(phase, event)
    }

    /// The words heard so far, as one answer.
    var heardText: String {
        heard.map(\.text).joined(separator: " ")
    }

    /// The carried words, then this utterance's; the last is soft while still being recognised.
    func showHeard(_ texts: [String], pendingLast: Bool) {
        heard = GettingReadyModel.words(carried + texts, utterance: turn, pendingLast: pendingLast && !texts.isEmpty)
    }

    /// F339: the turn is a spoken one, but the ear stays closed while Retro has the floor (its voice must never be
    /// the answer); `listen()` opens it when Retro is done. The composer reads as a spoken turn meanwhile.
    func holdEar() {
        closeEar()
        turn += 1
        composer = .listening
    }

    // MARK: - Turns

    /// The question on screen gets its turn: Retro asks it, or the ear simply listens.
    func beginTurn() {
        said = []
        nudged = false
        forgetAhead()
        guard let question else { return }
        // F338: the questions and Retro's own lines get their audio ahead (only what isn't ready is fetched), so
        // each starts the moment it is said
        voice?.prepare(questions.map(\.text) + VoiceRules.spokenLines)
        ask(chat?.asking ?? question.text)
    }

    /// Retro says `line` (a question, or a reply to a question back) with the ear closed (F339), then the ear opens
    /// clean, a short tail after its voice, so none of Retro's own voice is in the answer.
    func ask(_ line: String) {
        guard let voice else {
            step(.questionShown(speaks: false))
            listen()
            watchSilence()
            return
        }
        said.append(line)
        step(.questionShown(speaks: true))
        holdEar()
        speaking?.cancel()
        let (clock, tail) = (clock, earTail)
        speaking = Task { [weak self] in
            if await voice.speak(line) == .heard, tail > .zero {
                try? await Self.pause(tail, on: clock)
            }
            guard let self, !Task.isCancelled, phase == .questionSpeaking else { return }
            step(.questionSpoken)
            listen()
            watchSilence()
        }
    }

    /// Words from the ear. F339: while Retro has the floor the ear is closed; anything that still arrives then
    /// (a late partial from an ear just closed) is not the person's answer and is dropped.
    func hear(_ texts: [String]) {
        guard phase != .questionSpeaking, !nudging else { return }
        let words = withoutOwnVoice(texts)
        showHeard(words, pendingLast: true)
        guard !words.isEmpty else { return }
        ahead.lastWord = .now
        step(.heard)
        notePause()
    }

    /// The words without Retro's own voice at their start (the mic hears the speaker).
    func withoutOwnVoice(_ texts: [String]) -> [String] {
        said.isEmpty ? texts : VoiceRules.withoutEcho(texts, of: said)
    }

    /// A tap on the bar while Retro speaks: Retro stops, and the ear opens at once (the person wants the floor).
    func interruptSpeech() {
        speaking?.cancel()
        speaking = nil
        data.voice?.stop()
        guard phase == .questionSpeaking else { return }
        step(.bargedIn)
        listen()
        watchSilence()
    }

    /// The spoken conversation stops for now (the page left, the mic was turned off): Retro and the ear stop, and
    /// the audio session held for the whole conversation is let go (review PR #414 M1: once, not per turn).
    func leaveConversation() {
        stopVoice()
        stopHearing()
        data.voice?.rest()
    }

    /// Stops everything Retro is saying or waiting to say.
    func stopVoice() {
        speaking?.cancel()
        speaking = nil
        silence?.cancel()
        silence = nil
        pausing?.cancel()
        pausing = nil
        nudging = false
        silentLine = nil
        // an afterthought ear is closed here too, whatever is called next (review PR #417 N1)
        closeAfterthought()
        data.voice?.stop()
    }

    /// What an accepted utterance does. Returns the answer to send, or nil when a command took the turn.
    func take(_ reading: VoiceRules.Reading) async -> String? {
        if reading.finishedEarly {
            showHeard(reading.answer.split(whereSeparator: \.isWhitespace).map(String.init), pendingLast: false)
        }
        noteCommand(reading)
        switch reading.intent {
        case .answer, .dontKnow:
            return reading.answer
        case .holdOn:
            relisten()
        case .repeatQuestion:
            heard = []
            carried = []
            step(.askAgain)
            if let question {
                let line = chat?.asking ?? question.text
                chat?.retro(line)
                ask(line)
            }
        case .askedBack:
            heard = []
            carried = []
            step(.askAgain)
            let line = askedBackLine
            chat?.retro(line)
            ask(line)
        case .skip:
            await skip()
        case .goBack:
            goBackByVoice()
        }
        return nil
    }

    /// Nothing to send: with a voice the ear listens again (the person may not have started). False without one.
    func relistenIfTalking() -> Bool {
        guard voice != nil, !prefersTyping, isOnScreen else { return false }
        relisten()
        return true
    }

    private func relisten() {
        heard = []
        carried = []
        step(.keepListening)
        listen()
        watchSilence()
    }

    /// "skip": nothing is sent; Retro says so and asks the next question (asked again on a later launch).
    func skip() async {
        guard let key = question?.key, !isFinished, !isSending else { return }
        closeEar()
        heard = []
        carried = []
        skippedKeys.insert(key)
        drafts[key] = nil
        step(.moveOn)
        composer = .thinking
        chat?.retro(VoiceRules.skipLine)
        await say(VoiceRules.skipLine)
        composer = .typing
        await advance(from: key)
    }

    /// "go back": the last question again, its answer shown under it, listening for a new one that replaces it.
    func goBackByVoice() {
        guard canGoBack else {
            if !sayNothingBefore() {
                relisten()
            }
            return
        }
        if chat != nil {
            heard = [] // the command itself is never left behind as this question's draft
        }
        guard !backLeaves else {
            // the page's first question: back leaves for the page before, and nothing listens here any more
            back()
            return
        }
        back()
        draft = ""
        beginTurn()
    }

    /// After a spoken answer is kept: Retro says a short reflection of it, then the page moves on. Returns true when
    /// the person went on talking before Retro spoke (review PR #417 M3): then the answer carries on and nothing moves.
    /// O.chat: in the chat a typed answer is replied to as well, silently (`spoken` false), and a very short answer gets
    /// one smaller question in place of the reflection (true again: the same question is still being answered).
    func reflectBack(_ words: String, on key: Key, spoken: Bool = true) async -> Bool {
        guard let question, question.key == key, voice != nil || voiceOver || chat != nil else { return false }
        guard spoken else { return await replyInChat(to: words, question: question) }
        let smaller = smallerQuestion(after: words, on: key)
        let floor = openAfterthought(for: key)
        let (accepted, lastWord) = (ContinuousClock.now, ahead.lastWord)
        Platform.Speech.TimingLog.note(.quiet, from: lastWord)
        // F365: the line written ahead while the ear was still deciding, when the words are the same; else written
        // now. While it is being written the bar reads "thinking…", and "okay." is said if it takes more than a moment.
        let writing = smaller.map { line in (line: Task { line }, ahead: false) } ?? reflectionLine(for: words, question: question)
        let acknowledging = acknowledgeIfSlow(since: accepted)
        let line = await writing.line.value
        acknowledging.cancel()
        await acknowledging.value
        Platform.Speech.TimingLog.note(.written, from: accepted, note: writing.ahead ? "(written ahead)" : "(written after)")
        guard self.question?.key == key, isOnScreen else {
            closeAfterthought()
            return false
        }
        if await wentOnTalking(after: floor), self.question?.key == key, isOnScreen {
            // the reflection is held back (it was for half an answer) and nothing he said is dropped
            await carryOn(from: ownWords(words, on: key))
            return true
        }
        closeAfterthought()
        // O.chat: they went back, or the page left, while the ear was still open for more
        guard chat == nil || (self.question?.key == key && isOnScreen) else { return false }
        if let smaller {
            askSmaller(smaller, after: words, on: key, spoken: true)
            return true
        }
        step(.kept)
        chat?.retro(line)
        Platform.Speech.TimingLog.note(.whole, from: lastWord)
        await say(line)
        step(.reflected)
        return false
    }

    /// The seam's reflection, or the page's own line when it fails, is empty, or takes longer than the timeout.
    static func reflection(question: String, answer: String, from data: any Flows.FirstRun, clock: any Clock<Duration>) async -> String {
        let line = await withTaskGroup(of: String?.self) { group in
            group.addTask { await data.reflect(question: question, answer: answer) }
            group.addTask {
                try? await QuestionsModel.pause(VoiceTiming.reflectTimeout, on: clock)
                return nil
            }
            let first = await group.next()
            group.cancelAll()
            return first.flatMap(\.self)
        }
        let trimmed = line?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? VoiceRules.fallbackReflection : trimmed
    }

    /// Retro says a line with the ear closed; under VoiceOver it is announced and the page waits for it (A5).
    /// F338: a line with no audio is shown under the question for as long as it takes to read, never spoken by the phone.
    func say(_ line: String) async {
        if voiceOver {
            announce(line)
            try? await Self.pause(VoiceTiming.voiceOverCue, on: clock)
        } else if let voice, await voice.speak(line) == .silent {
            silentLine = line
            try? await Self.pause(VoiceTiming.reading(line), on: clock)
            if silentLine == line {
                silentLine = nil
            }
        }
    }

    /// O7: an answer over the door's limit is never sent; the words wait in the field and Retro says why.
    func refuseTooLong(_ words: String, key: Key) {
        failedKey = key
        tooLongKey = key
        failures += 1
        heard = []
        composer = .typing
        draft = Self.restored(failed: ownWords(words, on: key), typed: draft)
        step(.typed)
        if let voice {
            speaking?.cancel()
            speaking = Task { await voice.speak(VoiceRules.tooLongLine) }
        }
    }

    // MARK: - Quiet

    /// Complete silence on a question: Retro says "take your time." once, and keeps listening.
    func watchSilence() {
        silence?.cancel()
        guard let voice, !nudged else { return }
        let current = turn
        let clock = clock
        silence = Task { [weak self] in
            do {
                try await Self.pause(VoiceTiming.silentNudgeAfter, on: clock)
            } catch { return }
            guard let self, !Task.isCancelled, turn == current, phase == .listening, heard.count == carried.count, !nudged else { return }
            nudged = true
            said.append(VoiceRules.nudgeLine)
            // F339: the ear is closed while Retro says it, and opens again a short tail after
            holdEar()
            nudging = true
            if await voice.speak(VoiceRules.nudgeLine) == .heard, earTail > .zero {
                try? await Self.pause(earTail, on: clock)
            }
            // stopped by typing, the mic turned off, the app leaving or the page moving on: nothing listens again here
            guard !Task.isCancelled, nudging else { return }
            nudging = false
            guard isOnScreen, phase == .listening, composer == .listening else { return }
            listen()
        }
    }

    /// Words, then a quiet: a thinking pause (the ear decides when the answer is done). F365: a finished-looking
    /// answer's reflection starts being written now, ahead of the ear accepting it.
    func notePause() {
        pausing?.cancel()
        let current = turn
        let clock = clock
        pausing = Task { [weak self] in
            do {
                try await Self.pause(VoiceTiming.pauseNoticed, on: clock)
            } catch { return }
            guard let self, !Task.isCancelled, turn == current else { return }
            step(.paused)
            reflectAhead()
        }
    }

    static func pause(_ duration: Duration, on clock: any Clock<Duration>) async throws {
        try await clock.sleep(for: duration)
    }

    // MARK: - Interruptions

    /// The app left the foreground (a call, Siri, the home screen): Retro stops, the words go in the field.
    /// F320: `inactive` is the app only covered, not gone. When what covers it is iOS's own mic or speech prompt
    /// (the ear is asking), the ear stays open behind it and starts the moment the person allows it; before, the
    /// first question's prompt closed the ear, and the bar flipped to typing and back for each prompt.
    func sceneLeft(inactive: Bool = false) {
        chat?.away = Self.leaves(inactive: inactive, asking: ear?.isAskingAccess ?? false)
        let listens = composer == .listening || phase == .reflecting || phase == .questionSpeaking
        // Review PR #417 N1: while the bar reads "thinking…" the afterthought ear is open. The app leaving (or being
        // covered) always closes it: the mic never stays on behind the home screen. The answer already sent goes on.
        if isOnScreen, !listens, ahead.lingering != nil {
            closeAfterthought()
            data.voice?.rest()
            return
        }
        guard isOnScreen, listens, Self.leaves(inactive: inactive, asking: ear?.isAskingAccess ?? false) else { return }
        interrupted = composer == .listening
        stopVoice()
        data.voice?.rest()
        if composer == .listening {
            stopHearing()
            // what was heard stays a spoken answer when listening carries on from it
            spokenDraft = draft.isEmpty ? nil : draft
        }
        step(.typed)
    }

    /// Whether the scene changing stops the turn: always when the app goes to the background; when it is only
    /// covered, not while iOS's own permission prompt is what covers it.
    nonisolated static func leaves(inactive: Bool, asking: Bool) -> Bool {
        !(inactive && asking)
    }

    /// Back in the foreground: a turn that was interrupted listens again, carrying on from the field.
    func sceneReturned() {
        chat?.away = false
        guard interrupted else { return }
        interrupted = false
        guard isOnScreen, canListen, !prefersTyping, !isSending, !isFinished, composer == .typing else { return }
        if draft.isEmpty {
            beginTurn()
        } else {
            talkInstead()
        }
    }
}
