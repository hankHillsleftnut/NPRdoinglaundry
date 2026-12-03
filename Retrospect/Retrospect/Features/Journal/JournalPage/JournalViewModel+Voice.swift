//
//  JournalViewModel+Voice.swift
//  F576 (founder, 3 Dec): the journal's message box listens. A tap on the mic opens the phone's own ear
//  (`Flows.JournalEar`: on-device, nothing leaves the phone); the words land in the box as they are heard and
//  join the draft when listening stops (a tap on the mic, a quiet, a call, the app leaving, anything covering
//  the page). Nothing is sent by a pause: the person reads the words and sends them. The sound never leaves the
//  phone; the words do only when sent. Nothing here is logged: the words are the person's own.
//
import Foundation

/// The journal's voice, the pure parts.
enum JournalVoice {
    /// Why the mic can't be used: one line over the box.
    enum Note: Equatable {
        /// The mic or speech recognition is off for the app: the line carries the way to Settings.
        case micOff
        /// The ear closed before a word (a call, the recogniser giving up) or can't run right now.
        case failed

        var line: String {
            switch self {
            case .micOff: VoiceRules.micOffLine
            case .failed: JournalVoice.failedLine
            }
        }
    }

    static let failedLine = "didn't catch that. tap the mic to try again, or type."

    /// The mic is offered only when the host asks for it and its ear can listen: never a dead control.
    /// On the main actor: the ear is, and so is everything that asks.
    @MainActor
    static func offers(asked: Bool, ear: (any Flows.JournalEar)?) -> Bool {
        guard asked, let ear else { return false }
        return ear.canListen
    }

    /// What was typed, then what was heard, as the one draft: a single space between them, none added at the ends.
    static func text(typed: String, heard: [String]) -> String {
        let spoken = heard.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !spoken.isEmpty else { return typed }
        guard !typed.isEmpty else { return spoken }
        let joined = typed.last?.isWhitespace == true
        return typed + (joined ? "" : " ") + spoken
    }

    /// What the box says once the ear has closed: nothing after a quiet or when words were kept.
    static func note(closed reason: Flows.JournalEarClosed, heardAny: Bool) -> Note? {
        switch reason {
        case .refused: .micOff
        case .quiet: nil
        case .interrupted, .unavailable: heardAny ? nil : .failed
        }
    }

    /// Whether the scene changing closes the ear: always when the app goes to the background; when it is only
    /// covered (inactive), not while iOS's own mic or speech prompt is what covers it (F320).
    static func leaves(inactive: Bool, asking: Bool) -> Bool {
        !(inactive && asking)
    }
}

extension JournalViewModel {
    /// The box's words while it listens: the draft, then what has been heard so far.
    var voiceWords: String {
        JournalVoice.text(typed: draft, heard: heard)
    }

    /// The live voice level for the heat row, read once a frame (never observed: a frame redraws nothing else).
    var voiceLevel: Double? {
        ear?.level
    }

    /// The mic is offered: read when the page is built and again whenever the app comes back (the phone's speech
    /// model may have finished downloading, or the mic been allowed in Settings).
    func rereadVoice() {
        voice = JournalVoice.offers(asked: voiceAsked, ear: ear)
    }

    /// Whatever takes the page away closes the mic first: the drawer, an entry, the brief's sheet.
    func closeVoiceOnHandOff() {
        if let open = openDrawer {
            openDrawer = { [weak self] in
                self?.closeVoice()
                open()
            }
        }
        if let open = openEntry {
            openEntry = { [weak self] entry in
                self?.closeVoice()
                open(entry)
            }
        }
        if let open = openBrief {
            openBrief = { [weak self] in
                self?.closeVoice()
                open()
            }
        }
    }

    /// The mic: the ear opens and the box listens. The brief pauses (playing, or about to), so the mic never
    /// records it and the two never fight over the audio session.
    func talk() {
        guard voice, let ear, composerMode != .listening else { return }
        voiceNote = nil
        if playback?.state == .playing || playback?.state == .buffering {
            playback?.pause()
        }
        voiceTurn += 1
        let turn = voiceTurn
        heard = []
        composerMode = .listening
        let stream = ear.listen()
        hearing = Task { [weak self] in
            for await event in stream {
                guard let self, voiceTurn == turn, !Task.isCancelled else { return }
                receive(event)
            }
        }
    }

    func receive(_ event: Flows.JournalHeard) {
        guard composerMode == .listening else { return }
        switch event {
        case let .words(words):
            heard = words
        case let .closed(reason):
            settleVoice(note: JournalVoice.note(closed: reason, heardAny: !heard.isEmpty))
        }
    }

    /// The person stops it (the mic again). No more sound is taken, and the last words, still on their way out of
    /// the recogniser, are waited for: the box settles when the ear closes, a moment later.
    func stopTalking() {
        guard composerMode == .listening else { return }
        ear?.finish()
    }

    /// The page is going (another tab, a sheet, the brief starting, the app leaving): the mic closes now, and
    /// what has been heard stays in the box.
    func closeVoice() {
        guard composerMode == .listening else { return }
        ear?.stop()
        settleVoice(note: nil)
    }

    /// The app left the foreground or was covered: the mic never stays open behind another app or a call.
    func voiceSceneLeft(inactive: Bool) {
        guard composerMode == .listening, JournalVoice.leaves(inactive: inactive, asking: ear?.isAskingAccess ?? false) else { return }
        closeVoice()
    }

    /// Listening is over: what was heard joins the draft (so it is kept like typed words), and the box types again.
    private func settleVoice(note: JournalVoice.Note?) {
        hearing?.cancel()
        hearing = nil
        voiceTurn += 1
        draft = JournalVoice.text(typed: draft, heard: heard)
        heard = []
        composerMode = .muted
        voiceNote = note
    }
}
