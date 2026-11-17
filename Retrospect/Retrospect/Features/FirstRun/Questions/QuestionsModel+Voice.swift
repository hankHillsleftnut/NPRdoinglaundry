//
//  QuestionsModel+Voice.swift
//  WK.onboarding-voice (founder, 12 Nov): the questions as a conversation. Retro asks each question out loud with
//  the ear already open, so the person can talk over it; the ear accepts the answer after the quiet its words earn
//  (`VoiceRules.quiet(after:)`); Retro says a short reflection back (the reflect door, or its own line after
//  `VoiceTiming.reflectTimeout`), then asks the next. Commands in the words are done, never sent. Without a voice on
//  the seam (the sample, most tests) the turns are the same, silently. scopes/WK.onboarding-voice.md.
//
import Foundation

extension QuestionsModel {
    /// Retro's voice, unless VoiceOver is talking (its lines become announcements then).
    var voice: (any Platform.Speech.Speaking)? {
        voiceOver ? nil : data.voice
    }

    /// Retro has the floor: the composer shows "retro is speaking…" and a tap cuts in.
    var retroSpeaks: Bool {
        voice != nil && (phase == .questionSpeaking || phase == .reflecting)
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

    // MARK: - Turns

    /// The question on screen gets its turn: Retro asks it, or the ear simply listens.
    func beginTurn() {
        said = []
        nudged = false
        guard let question else { return }
        ask(question.text)
    }

    /// Retro says `line` with the ear open (a question, or a reply to a question back). Said through without
    /// anyone talking over it, the ear starts again clean, so none of Retro's own voice is in the answer.
    func ask(_ line: String) {
        guard let voice else {
            step(.questionShown(speaks: false))
            listen()
            watchSilence()
            return
        }
        said.append(line)
        step(.questionShown(speaks: true))
        listen()
        speaking?.cancel()
        speaking = Task { [weak self] in
            await voice.speak(line)
            guard let self, !Task.isCancelled, phase == .questionSpeaking else { return }
            step(.questionSpoken)
            listen()
            watchSilence()
        }
    }

    /// Words from the ear. Over Retro's question, enough of the person's own words stop it (barge-in).
    func hear(_ texts: [String]) {
        let words = withoutOwnVoice(texts)
        if phase == .questionSpeaking {
            guard words.count >= VoiceRules.bargeInWords else { return }
            interruptSpeech()
        }
        showHeard(words, pendingLast: true)
        guard !words.isEmpty else { return }
        step(.heard)
        notePause()
    }

    /// The words without Retro's own voice at their start (the mic hears the speaker).
    func withoutOwnVoice(_ texts: [String]) -> [String] {
        said.isEmpty ? texts : VoiceRules.withoutEcho(texts, of: said)
    }

    /// A tap on the bar while Retro speaks, or the person talking over it: Retro stops, the ear keeps listening.
    func interruptSpeech() {
        speaking?.cancel()
        speaking = nil
        data.voice?.stop()
        guard phase == .questionSpeaking else { return }
        step(.bargedIn)
        watchSilence()
    }

    /// Stops everything Retro is saying or waiting to say.
    func stopVoice() {
        speaking?.cancel()
        speaking = nil
        silence?.cancel()
        silence = nil
        pausing?.cancel()
        pausing = nil
        data.voice?.stop()
    }

    /// What an accepted utterance does. Returns the answer to send, or nil when a command took the turn.
    func take(_ reading: VoiceRules.Reading) async -> String? {
        if reading.finishedEarly {
            showHeard(reading.answer.split(whereSeparator: \.isWhitespace).map(String.init), pendingLast: false)
        }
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
                ask(question.text)
            }
        case .askedBack:
            heard = []
            carried = []
            step(.askAgain)
            ask(VoiceRules.askedBackLine)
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
        await say(VoiceRules.skipLine)
        composer = .typing
        await advance(from: key)
    }

    /// "go back": the last question again, its answer shown under it, listening for a new one that replaces it.
    func goBackByVoice() {
        guard canGoBack else {
            relisten()
            return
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

    /// After a spoken answer is kept: Retro says a short reflection of it, then the page moves on.
    func reflectBack(_ words: String, on key: Key) async {
        guard let question, question.key == key, voice != nil || voiceOver else { return }
        step(.kept)
        let line = await Self.reflection(question: question.text, answer: words, from: data, clock: clock)
        guard self.question?.key == key, isOnScreen else { return }
        await say(line)
        step(.reflected)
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
    func say(_ line: String) async {
        if voiceOver {
            announce(line)
            try? await Self.pause(VoiceTiming.voiceOverCue, on: clock)
        } else if let voice {
            await voice.speak(line)
        }
    }

    /// O7: an answer over the door's limit is never sent; the words wait in the field and Retro says why.
    func refuseTooLong(_ words: String, key: Key) {
        failedKey = key
        tooLongKey = key
        failures += 1
        heard = []
        composer = .typing
        draft = Self.restored(failed: words, typed: draft)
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
            await voice.speak(VoiceRules.nudgeLine)
        }
    }

    /// Words, then a quiet: a thinking pause (state only; the ear decides when the answer is done).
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
        let listens = composer == .listening || phase == .reflecting || phase == .questionSpeaking
        guard isOnScreen, listens, Self.leaves(inactive: inactive, asking: ear?.isAskingAccess ?? false) else { return }
        interrupted = composer == .listening
        stopVoice()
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
