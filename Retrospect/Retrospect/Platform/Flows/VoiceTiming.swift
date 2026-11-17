//
//  VoiceTiming.swift
//  WK.onboarding-voice: every timing of onboarding's spoken conversation, in one place, so the founder tunes
//  the feel on his phone here and nowhere else (scopes/WK.onboarding-voice.md). The rules that pick between
//  them are `VoiceRules`.
//
import Foundation

enum VoiceTiming {
    /// Quiet after a finished answer before it is accepted (F47, founder 12 Nov: "after a 5 second pause").
    static let acceptAfterQuiet: Duration = .seconds(5)
    /// Quiet after filler ("um"), a correction or an unfinished sentence ("and…"): they are still thinking.
    static let graceAfterUnfinished: Duration = .seconds(8)
    /// Quiet after "wait", "hold on" or "let me think".
    static let graceAfterHoldOn: Duration = .seconds(20)
    /// Quiet after a whole-utterance command ("skip", "go back", "that's it"): commands should feel quick.
    static let commandQuiet: Duration = .milliseconds(1200)
    /// Quiet after words before the turn counts as a thinking pause (state only; nothing is decided).
    static let pauseNoticed: Duration = .seconds(1)
    /// Complete silence (no words at all) before Retro says "take your time." once.
    static let silentNudgeAfter: Duration = .seconds(12)
    /// The longest the app waits for the reflection door before its own acknowledgement. F340: the reflection is a
    /// real model call now (the server gives it 4 s, then sends a neutral line), so the app waits a little past that.
    static let reflectTimeout: Duration = .seconds(6)
    /// F339: after Retro's voice ends, how long before the mic opens, so the room's tail of its last word is never
    /// heard as the answer.
    static let earOpensAfterVoice: Duration = .milliseconds(300)
    /// F338: the longest one line's audio is waited for (a reflection, or a question on the very first launch);
    /// past it the line is shown silently.
    static let voiceFetchTimeout: Duration = .seconds(4)
    /// F338: the fixed lines are fetched ahead in one request, with nobody waiting on it.
    static let voicePrepareTimeout: Duration = .seconds(20)
    /// F338: after the voice door fails, how long before it is asked again (lines are shown silently meanwhile).
    static let voiceRetryAfter: Duration = .seconds(30)
    /// F338: a line with no audio stays on screen long enough to read: a beat, plus a little per character, capped.
    static let silentLineBeat: Duration = .milliseconds(1200)
    static let silentLinePerCharacter: Duration = .milliseconds(45)
    static let silentLineLongest: Duration = .milliseconds(4500)

    /// How long a line shown silently stays up.
    static func reading(_ line: String) -> Duration {
        min(silentLineLongest, silentLineBeat + silentLinePerCharacter * line.count)
    }
    /// After the recogniser is told to finish, how long its final words may take.
    static let finalResultWait: Duration = .milliseconds(500)
    /// VoiceOver: after the "got it." cue, before the page moves on (A5).
    static let voiceOverCue: Duration = .milliseconds(1500)
}
