//
//  QuestionsModel+ReflectAhead.swift
//  F365 (founder, 16 Nov, on his phone): "The amount of time it takes for me to get a response voice-wise, in the
//  onboarding, not great." The reflection used to start only after the answer was accepted, saved and sent: a model
//  call, then a voice request, all after the quiet. Now:
//    1. when the words pause and look like a finished answer (`VoiceTiming.pauseNoticed`), the reflection for them is
//       written AHEAD, and its audio asked for, while the ear is still deciding the answer is over;
//    2. when the answer is accepted with the same words, that line is used: usually it is already there;
//    3. if it is not there `VoiceTiming.acknowledgeAfter` after the answer is accepted, Retro says "okay." at once
//       (its audio is on the phone already), then the reflection.
//  At most `VoiceTiming.reflectionsAhead` lines are written ahead per question; words that change get a new one.
//  Nothing is stored: a line written for words the person went on from is dropped.
//
import Foundation

/// The reflection being written ahead of the answer being accepted, and this turn's timing marks.
struct ReflectAhead {
    var words = ""
    var key: Flows.QuestionKey?
    var line: Task<String, Never>?
    var count = 0
    /// When the last new word was heard (for the debug timing log).
    var lastWord: ContinuousClock.Instant?

    /// Review PR #417 M3, the afterthought (what the ear hears between the answer being accepted and Retro speaking):
    /// how long Retro stays quiet after an answer is accepted, with the ear open (tests set zero: no afterthought ear).
    var afterthought: Duration = VoiceTiming.afterthoughtFloor
    /// What the afterthought ear has heard, in order, until it is taken up as the answer carrying on.
    var more: [Flows.Heard] = []
    /// The afterthought was taken up: the ear's events go straight to the turn from here on.
    var resumed = false
    var lingering: Task<Void, Never>?

    /// Words were heard after the answer was accepted.
    var heardMore: Bool {
        more.contains { event in
            switch event {
            case let .partial(texts), let .timedOut(texts): !texts.isEmpty
            case .ended: false
            }
        }
    }
}

extension QuestionsModel {
    /// The answer as it would be sent if the ear accepted it now; nil while it is a command, unfinished, or empty.
    var answerSoFar: String? {
        let own = Array(heard.map(\.text).dropFirst(carried.count))
        let reading = VoiceRules.read(own)
        guard reading.intent == .answer, !VoiceRules.isUnfinished(own) else { return nil }
        let words = joined((carried + [reading.answer]).filter { !$0.isEmpty }.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines))
        return words.isEmpty || VoiceRules.isTooLong(words) ? nil : words
    }

    /// The words paused and look finished: start writing their reflection now (once per wording, a few per question).
    func reflectAhead() {
        // only while the ear is open: once the answer is accepted, `reflectBack` owns the line
        guard voice != nil, composer == .listening, ear != nil, let question, ahead.count < VoiceTiming.reflectionsAhead, let words = answerSoFar,
              ahead.words != words || ahead.key != question.key, smallerQuestion(after: words, on: question.key) == nil
        else { return }
        ahead.line?.cancel()
        ahead.count += 1
        ahead.words = words
        ahead.key = question.key
        ahead.line = writing(question.text, words)
    }

    /// Writes the reflection and asks for its audio, so the voice has it by the time it is said.
    func writing(_ question: String, _ words: String) -> Task<String, Never> {
        let (data, clock, voice) = (data, clock, voice)
        return Task {
            let line = await Self.reflection(question: question, answer: words, from: data, clock: clock)
            if !Task.isCancelled {
                voice?.warm(line)
            }
            return line
        }
    }

    /// The reflection for the accepted words: the one written ahead when the words are the same, else written now.
    func reflectionLine(for words: String, question: Flows.FirstRunQuestion) -> (line: Task<String, Never>, ahead: Bool) {
        defer {
            ahead.line = nil
            ahead.words = ""
        }
        if ahead.key == question.key, ahead.words == words, let line = ahead.line {
            return (line, true)
        }
        ahead.line?.cancel()
        return (writing(question.text, words), false)
    }

    /// Says "okay." if the reflection is still being written a moment after the answer was accepted. Cancel it when
    /// the reflection arrives; if it is already speaking, it finishes its one word first.
    func acknowledgeIfSlow(since accepted: ContinuousClock.Instant) -> Task<Void, Never> {
        guard let voice else { return Task {} }
        let clock = clock
        return Task { [weak self] in
            do {
                try await Self.pause(VoiceTiming.acknowledgeAfter, on: clock)
            } catch { return }
            // never over the person: if they have gone on talking, "mm." is not said; else the ear closes first
            guard let self, !Task.isCancelled, isOnScreen, !someoneIsTalking else { return }
            closeAfterthought()
            said.append(VoiceRules.acknowledgeLine)
            Platform.Speech.TimingLog.note(.acknowledged, from: accepted)
            await voice.speak(VoiceRules.acknowledgeLine)
        }
    }

    /// A new turn: nothing written ahead carries over.
    func forgetAhead() {
        ahead.line?.cancel()
        let afterthought = ahead.afterthought
        ahead = ReflectAhead()
        ahead.afterthought = afterthought
    }

    // MARK: - The afterthought (review PR #417 M3)

    /// The answer was accepted, perhaps too soon (the recogniser puts a full stop at a pause). The ear opens again
    /// at once and stays open until Retro is about to speak; the bar still reads "thinking…". Returns the least
    /// time Retro stays quiet. Without a voice, or with the afterthought off, nothing listens.
    func openAfterthought(for key: Key) -> Task<Void, Never> {
        // the task reading the last afterthought is never cancelled (a turn that carried on runs inside it): closing
        // the ear ends its stream, and `turn` moving on makes anything late a no-op
        ahead.lingering = nil
        ahead.more = []
        ahead.resumed = false
        guard voice != nil, ahead.afterthought > .zero, let ear = data.listening(for: key) else { return Task {} }
        closeEar()
        turn += 1
        let current = turn
        self.ear = ear
        let stream = ear.listen()
        ahead.lingering = Task { [weak self] in
            for await event in stream {
                guard let self, turn == current, !Task.isCancelled else { return }
                if ahead.resumed {
                    await receive(event)
                } else {
                    ahead.more.append(event)
                }
            }
        }
        let (clock, floor) = (clock, ahead.afterthought)
        return Task { try? await Self.pause(floor, on: clock) }
    }

    /// A voice is at the afterthought ear right now, or it has already heard words.
    var someoneIsTalking: Bool {
        ahead.heardMore || (ahead.lingering != nil && (ear?.level ?? 0) > VoiceTiming.stillTalkingLevel)
    }

    /// Before Retro speaks: has the person gone on? Waits out the quiet floor, then, while there is a voice at the
    /// mic but no words yet, a little longer (never past `afterthoughtLongest`).
    func wentOnTalking(after floor: Task<Void, Never>) async -> Bool {
        guard ahead.lingering != nil else { return false }
        await floor.value
        var waited = ahead.afterthought
        while !ahead.heardMore, someoneIsTalking, waited < VoiceTiming.afterthoughtLongest {
            try? await Self.pause(VoiceTiming.afterthoughtSlice, on: clock)
            waited += VoiceTiming.afterthoughtSlice
        }
        return ahead.heardMore
    }

    /// Retro is about to speak, or the conversation stops (the app leaves, the page leaves, typing): the afterthought
    /// ear closes, the recogniser and its engine with it, and nothing it half-heard is kept. This is the only place
    /// that ends an afterthought, so no order of calls can leave the mic open (review PR #417 N1).
    func closeAfterthought() {
        let wasOpen = ahead.lingering != nil
        ahead.lingering = nil
        ahead.more = []
        guard wasOpen else { return }
        turn += 1
        closeEar()
    }

    /// The person went on talking after the answer was accepted: the accepted words lead, the new ones follow, and
    /// the turn is a listening one again. When it ends, the whole answer is sent again and replaces the first.
    func carryOn(from words: String) async {
        carried = words.split(whereSeparator: \.isWhitespace).map(String.init)
        carriedSpoken = true
        composer = .listening
        step(.keepListening)
        showHeard([], pendingLast: false)
        let heardSoFar = ahead.more
        ahead.more = []
        ahead.resumed = true
        watchSilence()
        for event in heardSoFar {
            await receive(event)
        }
    }
}
