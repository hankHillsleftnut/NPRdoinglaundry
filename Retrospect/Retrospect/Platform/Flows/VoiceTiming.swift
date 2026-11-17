//
//  VoiceTiming.swift
//  WK.onboarding-voice: every timing of onboarding's spoken conversation, in one place, so the founder tunes
//  the feel on his phone here and nowhere else (scopes/WK.onboarding-voice.md). The rules that pick between
//  them are `VoiceRules`.
//
import Foundation

enum VoiceTiming {
    // F365, F371 (founder, 16 Nov): "if I stop speaking, it recognizes that faster and better" ... "automatically
    // knows when to stop", not a fixed timer. F371 supersedes F47's 5 s pause. The end of a turn is decided from
    // what was said and how (`Platform.Speech.TurnEnding`): a short base window, shorter when the words are a
    // complete sentence, much longer when they stop mid-thought, held open while a voice is still at the mic.
    /// Quiet after a sentence the recogniser closed with a full stop, "?" or "!": the turn is over quickly.
    static let acceptAfterQuiet: Duration = .milliseconds(800)
    /// The base window: words with no closing punctuation, or a transcript the recogniser is still revising.
    static let acceptAfterOpen: Duration = .milliseconds(1200)
    /// Quiet after filler ("um"), a correction, a comma or a joining word ("and…"): they are mid-thought, never cut off.
    static let graceAfterUnfinished: Duration = .milliseconds(3500)
    /// Quiet after "wait", "hold on" or "let me think".
    static let graceAfterHoldOn: Duration = .seconds(12)
    /// Quiet after a whole-utterance command ("skip", "go back", "that's it"): commands should feel quick.
    static let commandQuiet: Duration = .milliseconds(600)
    /// F365: when the quiet runs out but the mic still hears a voice (sound not yet turned into words), the answer
    /// stays open in short slices until it is quiet, and never longer than the cap (a noisy room can't hold it).
    static let stillTalkingLevel = 0.18
    static let stillTalkingSlice: Duration = .milliseconds(300)
    static let stillTalkingLongest: Duration = .milliseconds(2400)
    /// Quiet after words before the turn counts as a thinking pause. F365: this is also when a finished-looking
    /// answer's reflection starts being written, ahead of the answer being accepted.
    /// Longer than the gap between a calm talker's words (about 0.4 s), so a line is not written ahead per word.
    static let pauseNoticed: Duration = .milliseconds(450)
    /// F365: at most this many reflections are written ahead for one question (each is a small model call).
    static let reflectionsAhead = 2
    /// Review PR #417 M3: after an answer is accepted the ear opens again at once, and Retro says nothing for at
    /// least this long. If he goes on talking (the recogniser put a full stop at a pause and the turn ended early),
    /// his words carry on the same answer and nothing is lost.
    static let afterthoughtFloor: Duration = .milliseconds(400)
    /// While a voice is at the mic but no word has come out of the recogniser yet, Retro waits in these slices,
    /// up to this long after the answer was accepted, before it speaks.
    static let afterthoughtSlice: Duration = .milliseconds(150)
    static let afterthoughtLongest: Duration = .milliseconds(1500)
    /// F371 ("only when slow"): when the reflection is not ready this long after the answer is accepted, Retro says
    /// "mm." at once (its audio is already on the phone), then the reflection. Faster than this, no "mm.".
    static let acknowledgeAfter: Duration = .milliseconds(400)
    /// Complete silence (no words at all) before Retro says "take your time." once.
    static let silentNudgeAfter: Duration = .seconds(12)
    /// The longest the app waits for the reflection door before its own acknowledgement. F340: the reflection is a
    /// real model call now (the server gives it 3 s, then sends a neutral line), so the app waits a little past that.
    static let reflectTimeout: Duration = .seconds(4)
    /// F339: after Retro's voice ends, how long before the mic opens, so the room's tail of its last word is never
    /// heard as the answer.
    static let earOpensAfterVoice: Duration = .milliseconds(300)
    /// F338, review PR #414 M2: how long a line waits for its audio before the words are shown instead (a cold or
    /// slow server must not stall the conversation). The audio keeps loading behind it for the lines that follow.
    static let voiceWait: Duration = .milliseconds(2500)
    /// F338: how long one line's request may take on the wire (the server gives the provider 3.5 s, under this).
    static let voiceFetchTimeout: Duration = .seconds(4)
    /// F338: the fixed lines are fetched ahead in one request, with nobody waiting on it.
    static let voicePrepareTimeout: Duration = .seconds(20)
    /// F338: after the voice door fails or is slow, how long before a line waits on it again (lines are shown
    /// silently meanwhile; audio that lands in that time ends it early).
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
    static let finalResultWait: Duration = .milliseconds(350)
    /// VoiceOver: after the "got it." cue, before the page moves on (A5).
    static let voiceOverCue: Duration = .milliseconds(1500)
}
