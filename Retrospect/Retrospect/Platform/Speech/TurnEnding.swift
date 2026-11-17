import Foundation

extension Platform.Speech {
    /// F371 (founder, 16 Nov): the ear should "automatically know when to stop", not run a fixed timer. This is the
    /// one seam that decides it: given what has been heard so far, how long must the quiet last before the turn is
    /// over? `LiveListening` asks it on every change of the words, and still holds the turn open while a voice is at
    /// the mic (`VoiceTiming.stillTalkingLevel`).
    ///
    /// Today's implementation is rules on the transcript (`RuleTurnEnding`). The seam is here so a model can replace
    /// it without touching the ear: the open Smart Turn model (CoreML, audio-in, on the phone; research
    /// VOICE-AGENT-SOTA-16nov §3.1) would conform by answering a short window when it judges the turn finished and
    /// a long one when not. It needs the turn's audio, so that conformer will take the recogniser's buffers in its
    /// initialiser; the ear's call stays as it is.
    protocol TurnEnding: Sendable {
        /// `words`: the utterance so far. `stable`: the recogniser only added to its earlier words on the last
        /// change (false when it went back and revised them: it is still deciding what was said).
        func quiet(after words: [String], stable: Bool) -> Duration
    }

    /// The rules: `VoiceRules.quiet(after:)` (complete sentence: short; mid-thought, filler or a joining word: long;
    /// "hold on": longest; a command: quickest), and never the shortest window while the transcript is being revised.
    struct RuleTurnEnding: TurnEnding {
        func quiet(after words: [String], stable: Bool) -> Duration {
            let earned = VoiceRules.quiet(after: words)
            return stable ? earned : max(earned, VoiceTiming.acceptAfterOpen)
        }
    }
}
