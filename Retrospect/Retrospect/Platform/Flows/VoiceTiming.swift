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
    /// The longest the app waits for the reflection door before its own acknowledgement.
    static let reflectTimeout: Duration = .seconds(3)
    /// After the recogniser is told to finish, how long its final words may take.
    static let finalResultWait: Duration = .milliseconds(500)
    /// VoiceOver: after the "got it." cue, before the page moves on (A5).
    static let voiceOverCue: Duration = .milliseconds(1500)
}
