@testable import Retrospect
import SwiftUI
import Testing

/// C14: with voice off (nothing records yet) the corner is only the send: no mic, and a tap
/// never says "listening…" while keeping nothing. With voice on nothing changes.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct RVoiceComposerTests {
    @Test("VoiceOver announces that timed-out words remain in the field")
    func timeoutAnnouncement() {
        let announcement = RVoiceComposer.transitionAnnouncement(from: .listening, to: .muted, keepsAnswer: true, text: "hello")
        #expect(announcement == "stopped listening. your words are in the field.")
        #expect(RVoiceComposer.transitionAnnouncement(from: .listening, to: .muted, keepsAnswer: true, text: "") == nil)
        #expect(RVoiceComposer.transitionAnnouncement(from: .listening, to: .muted, keepsAnswer: false, text: "hello") == nil)
    }

    @Test("voice off: no corner while the field is empty; the send once there are words")
    func voiceOffCorner() {
        #expect(!RVoiceComposer.showsCorner(voice: false, mode: .muted, text: ""))
        #expect(RVoiceComposer.showsCorner(voice: false, mode: .muted, text: "hi"))
        #expect(RVoiceComposer.cornerTap(voice: false, mode: .muted, text: "") == .none)
        #expect(RVoiceComposer.cornerTap(voice: false, mode: .muted, text: "hi") == .send)
    }

    @Test("voice on (the default): the mic toggles talking and typing, and words send")
    func voiceOnUnchanged() {
        let composer = RVoiceComposer(mode: .constant(.muted), text: .constant(""))
        #expect(composer.voice)
        #expect(RVoiceComposer.showsCorner(voice: true, mode: .muted, text: ""))
        #expect(RVoiceComposer.cornerTap(voice: true, mode: .muted, text: "") == .toggle(to: .listening))
        #expect(RVoiceComposer.cornerTap(voice: true, mode: .listening, text: "") == .toggle(to: .muted))
        #expect(RVoiceComposer.cornerTap(voice: true, mode: .muted, text: "hi") == .send)
    }

    @Test("while Retro speaks VoiceOver never calls the corner 'stop listening': the host's name, or 'type instead'")
    func speakingCornerLabel() {
        let composer = RVoiceComposer(mode: .constant(.speaking), text: .constant(""))
        #expect(composer.speakingCornerLabel == "type instead")
        let speaking = RVoiceComposer.cornerLabel(isSend: false, mode: .speaking, speaking: composer.speakingCornerLabel)
        #expect(speaking == "type instead")
        #expect(!speaking.contains("listening"))
        // ON-5's corner moves on, so it says so
        #expect(RVoiceComposer.cornerLabel(isSend: false, mode: .speaking, speaking: PrivacyModel.moveOnAction) == "move on")
        // the other states keep their words
        #expect(RVoiceComposer.cornerLabel(isSend: false, mode: .listening, speaking: "move on") == "stop listening, type instead")
        #expect(RVoiceComposer.cornerLabel(isSend: false, mode: .muted, speaking: "move on") == "talk instead")
        #expect(RVoiceComposer.cornerLabel(isSend: true, mode: .muted, speaking: "move on") == "send")
    }

    @Test("the journal's bar: new journal at rest, done in the corner; every other host keeps its words")
    func journalPage() {
        let plain = RVoiceComposer(mode: .constant(.muted), text: .constant(""))
        #expect(plain.placeholder == "message retro…")
        #expect(plain.page == nil)
        let journal = plain.journalPage(margin: 24, heading: "today · 9:41", open: .constant(false)) {}
        #expect(journal.placeholder == "new journal")
        #expect(journal.fieldLabel == "new journal")
        #expect(journal.page == .init(margin: 24, heading: "today · 9:41"))
        #expect(journal.voice, "the mic stays when the host has one")
        #expect(RVoiceComposer.cornerLabel(isSend: true, mode: .muted, speaking: "", completes: true) == "done, complete journal")
        #expect(RVoiceComposer.cornerLabel(isSend: false, mode: .muted, speaking: "", completes: true) == "talk instead")
    }

    @Test("the page follows its open state, never the words; voice turns stay the bar (J2)")
    func writingPage() {
        #expect(RVoiceComposer.isWriting(mode: .muted, open: true))
        #expect(!RVoiceComposer.isWriting(mode: .muted, open: false))
        #expect(!RVoiceComposer.isWriting(mode: .listening, open: true))
        #expect(RVoiceComposer.discardWord(text: "") == "close")
        #expect(RVoiceComposer.discardWord(text: "a") == "discard")
    }

    @Test("F576, the journal's box: the heat row replaces the big glow, the mic invites, and stopping keeps the words")
    func journalVoice() {
        let plain = RVoiceComposer(mode: .constant(.muted), text: .constant(""))
        #expect(plain.heat == nil)
        #expect(!plain.keepsAnswer)
        // every other host: the glow while listening, as before
        #expect(RVoiceComposer.glows(mode: .listening, heat: nil))
        #expect(RVoiceComposer.glows(mode: .muted, heat: nil) == false)
        let journal = plain.journalVoice(words: "slept badly") { 0.4 }
        #expect(journal.heat == RVoiceComposer.Heat(words: "slept badly"))
        #expect(journal.heat?.palette == .heatMap)
        #expect(journal.keepsAnswer)
        #expect(journal.levelSource?() == 0.4)
        // the journal stays calm: the row is the one lit thing, unless the host asks for the glow too
        #expect(RVoiceComposer.glows(mode: .listening, heat: journal.heat) == false)
        let glowing = RVoiceComposer.Heat(words: "", glow: true)
        #expect(RVoiceComposer.glows(mode: .listening, heat: glowing))
        #expect(RVoiceComposer.glows(mode: .muted, heat: glowing) == false)
        // its mic is an invitation at rest, never slashed; while it listens the corner is as everywhere else
        #expect(RVoiceComposer.micSymbol(mode: .muted, ink: true, invites: true) == "mic")
        #expect(RVoiceComposer.micSymbol(mode: .muted, ink: false, invites: true) == "mic")
        #expect(RVoiceComposer.micSymbol(mode: .listening, ink: false, invites: true) == "mic.slash")
        #expect(RVoiceComposer.micSymbol(mode: .listening, ink: true, invites: true) == "mic")
        // long dictation: four lines' room, the rest clipped from the top
        #expect(RVoiceComposer.heardHeight(lineHeight: 22) == 88)
        #expect(RVoiceComposer.micSymbol(mode: .muted, ink: true) == "mic.slash")
        #expect(RVoiceComposer.micSymbol(mode: .listening, ink: true) == "mic")
        // VoiceOver hears the state and the words so far
        #expect(RVoiceComposer.heardLabel(words: "") == "listening")
        #expect(RVoiceComposer.heardLabel(words: "slept badly") == "listening. so far: slept badly")
        #expect(RVoiceComposer.transitionAnnouncement(from: .listening, to: .muted, keepsAnswer: journal.keepsAnswer, text: "slept badly") != nil)
    }

    @Test("founder 9 Dec: one waveform while listening, next to \"listening\"; the mic beside it is plain")
    func plainMicBesideTheBars() {
        #expect(!RVoiceComposer.micBreathes(mode: .listening, isSend: false, showsBars: true), "the bars already show the voice")
        #expect(RVoiceComposer.micBreathes(mode: .listening, isSend: false, showsBars: false), "the journal's heat row has no bars")
        #expect(!RVoiceComposer.micBreathes(mode: .muted, isSend: false, showsBars: false))
        #expect(!RVoiceComposer.micBreathes(mode: .listening, isSend: true, showsBars: false), "send never breathes")
    }

    @Test("founder 10 Dec: the bar is still a pill, with squircle ends that ease into the flat top")
    func squirclePill() {
        let rect = CGRect(x: 0, y: 0, width: 354, height: 56)
        let pill = RShape.composer.path(in: rect)
        let capsule = Capsule(style: .circular).path(in: rect)
        // still a pill: it reaches both ends at the middle and the full height in the middle
        #expect(pill.contains(CGPoint(x: 0.5, y: 28)))
        #expect(pill.contains(CGPoint(x: 353.5, y: 28)))
        #expect(pill.contains(CGPoint(x: 177, y: 0.5)))
        // squircle: near the corner it holds more than a capsule's half circle does
        let corner = CGPoint(x: 10, y: 6)
        #expect(pill.contains(corner))
        #expect(!capsule.contains(corner))
        // the same shape insets for strokes, and a square well is a whole squircle inside its box
        #expect(RShape.composer.inset(by: 4).path(in: rect).boundingRect.insetBy(dx: -4, dy: -4).equalTo(rect))
        let well = RSquirclePill().path(in: CGRect(x: 0, y: 0, width: 32, height: 32)).boundingRect
        #expect(abs(well.width - 32) < 0.01 && abs(well.height - 32) < 0.01)
    }
}
