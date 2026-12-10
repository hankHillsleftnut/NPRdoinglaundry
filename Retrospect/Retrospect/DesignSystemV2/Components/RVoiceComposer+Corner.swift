//
//  RVoiceComposer+Corner.swift
//  Retrospect
//
//  The corner button's symbol and VoiceOver name, as pure functions (moved out of RVoiceComposer.swift to keep
//  that file and its struct under the lint limits; no behaviour change).
//

import SwiftUI

extension RVoiceComposer {
    /// Ink shows the mic's state (D3: slashed when muted); the SF corner showed what a tap would do.
    /// The journal's box (F576) is typed in first, so at rest its mic is an invitation, never slashed; while it
    /// listens the corner is what it is everywhere else (SF: the slash a tap would bring; ink: the breathing mic).
    static func micSymbol(mode: Mode, ink: Bool, invites: Bool = false) -> String {
        if invites, mode == .muted {
            return "mic"
        }
        return (mode == .muted) == ink ? "mic.slash" : "mic"
    }

    /// Whether the listening mic plays its ambient waves: never beside the listening bars (founder 9 Dec: one
    /// waveform, next to "listening"), only where the box shows the voice another way (the journal's heat row).
    static func micBreathes(mode: Mode, isSend: Bool, showsBars: Bool) -> Bool {
        mode == .listening && !isSend && !showsBars
    }

    /// The corner while Retro speaks switches to typing, by default.
    static let typeInstead = "type instead"

    /// The corner's VoiceOver name: what a tap on it does in this state.
    /// On the journal's page the words aren't sent to anyone: the corner completes the journal.
    static func cornerLabel(isSend: Bool, mode: Mode, speaking: String, completes: Bool = false) -> String {
        if isSend {
            return completes ? "done, complete journal" : "send"
        }
        switch mode {
        case .muted:
            return "talk instead"
        case .speaking:
            return speaking
        case .listening, .thinking:
            return "stop listening, type instead"
        }
    }
}
