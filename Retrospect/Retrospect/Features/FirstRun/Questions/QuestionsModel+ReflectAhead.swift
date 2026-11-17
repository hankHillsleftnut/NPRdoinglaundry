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
}

extension QuestionsModel {
    /// The answer as it would be sent if the ear accepted it now; nil while it is a command, unfinished, or empty.
    var answerSoFar: String? {
        let own = Array(heard.map(\.text).dropFirst(carried.count))
        let reading = VoiceRules.read(own)
        guard reading.intent == .answer, !VoiceRules.isUnfinished(own) else { return nil }
        let words = (carried + [reading.answer]).filter { !$0.isEmpty }.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        return words.isEmpty || VoiceRules.isTooLong(words) ? nil : words
    }

    /// The words paused and look finished: start writing their reflection now (once per wording, a few per question).
    func reflectAhead() {
        // only while the ear is open: once the answer is accepted, `reflectBack` owns the line
        guard voice != nil, composer == .listening, ear != nil, let question, ahead.count < VoiceTiming.reflectionsAhead, let words = answerSoFar,
              ahead.words != words || ahead.key != question.key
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
            guard let self, !Task.isCancelled, isOnScreen else { return }
            said.append(VoiceRules.acknowledgeLine)
            Platform.Speech.TimingLog.note(.acknowledged, from: accepted)
            await voice.speak(VoiceRules.acknowledgeLine)
        }
    }

    /// A new turn: nothing written ahead carries over.
    func forgetAhead() {
        ahead.line?.cancel()
        ahead = ReflectAhead()
    }
}
