//
//  RSessionSound.swift
//  F382 (founder, 16 Nov): "as soon as a podcast starts, there needs to be like an interaction sound ... an upward
//  kind of sound that sounds like you've just tapped something. And ... when you get rid of the podcast or close the
//  podcast ... an ending sound ... sounds that indicate the starting of a session and the closing of a session."
//
//  Two cues, start (up, "picked up") and end (down, resolved), 220-350 ms, peaking near -12 dBFS. The files are made
//  by scripts/sounds/make_session_sounds.py (nothing downloaded), in three variants; `RSessionSound.variant` is the
//  one constant that picks which the app plays.
//
//  Played as system sounds (AudioServices), not through the app's audio session: they follow the ring/silent switch,
//  never take or duck the podcast's `.playback` session, and are loaded ahead so a cue starts at once.
//  `RSessionSoundTracker` decides when a session starts and ends, and is the only thing that asks for a cue, so one
//  session never plays two starts.
//
import AudioToolbox
import Foundation
import SwiftUI

enum RSessionSound {
    enum Cue: String, CaseIterable, Sendable {
        case start, end
    }

    /// The three pairs the founder picks from (pipeline/state/w10-16nov/options).
    enum Variant: String, CaseIterable, Sendable {
        /// One warm tone that slides up a fourth, and back down to rest.
        case a
        /// Two soft taps a fifth apart: low then high, high then low.
        case b
        /// A soft knock on a low body that lifts, and settles.
        case c
    }

    /// The pair the app plays. Change this one line to switch.
    static let variant: Variant = .a

    /// "interface sounds" in settings; on until the person turns it off.
    static let settingKey = "settings.interfaceSounds"

    static func isOn(in defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: settingKey) as? Bool ?? true
    }

    static func fileName(_ cue: Cue, variant: Variant = variant) -> String {
        "session-\(cue.rawValue)-\(variant.rawValue)"
    }

    static func url(_ cue: Cue, variant: Variant = variant, in bundle: Bundle = .main) -> URL? {
        bundle.url(forResource: fileName(cue, variant: variant), withExtension: "caf")
    }
}

/// Something that can play a cue; tests count what was asked for.
@MainActor
protocol RSessionSoundPlaying: AnyObject {
    func play(_ cue: RSessionSound.Cue)
}

/// The cues as system sounds, loaded once.
@MainActor
final class RSessionSoundPlayer: RSessionSoundPlaying {
    static let shared = RSessionSoundPlayer()

    private var sounds: [RSessionSound.Cue: SystemSoundID] = [:]

    /// Loads both cues, so the first play does not wait for the file. Safe to call again.
    func prepare() {
        for cue in RSessionSound.Cue.allCases where sounds[cue] == nil {
            guard let url = RSessionSound.url(cue) else { continue }
            var sound: SystemSoundID = 0
            if AudioServicesCreateSystemSoundID(url as CFURL, &sound) == kAudioServicesNoError {
                sounds[cue] = sound
            }
        }
    }

    func play(_ cue: RSessionSound.Cue) {
        prepare()
        guard let sound = sounds[cue] else { return }
        // a system sound: silent with the ring/silent switch off, and it never touches the podcast's audio session
        AudioServicesPlaySystemSound(sound)
    }
}

/// When a listening session starts and ends (F382). A session is one episode, from the moment its player opens (or
/// it starts playing from a tap elsewhere) until that episode leaves the one player.
///
/// - The player opens, or an episode starts sounding with no session: start.
/// - Another episode takes over: start, once, and no end for the one it replaced.
/// - The mini player opening the full player, a pause, a resume, buffering: nothing (the same session).
/// - The full player closes, playing or paused: nothing, ever. The episode stays in the mini player, the session
///   with it, so opening it again from there is silent too.
/// - The episode leaves the player (unloaded, signed out, a brief takes the player): end.
struct RSessionSoundTracker: Equatable, Sendable {
    /// What the app shows and plays at one moment.
    struct Input: Equatable, Sendable {
        /// The episode whose player sheet is up.
        var presented: String?
        /// The episode the one player holds (nil for nothing, and for a brief).
        var held: String?
        /// The player is making sound or about to (playing, buffering).
        var sounding = false
    }

    /// The episode of the session that is open now.
    private(set) var session: String?
    /// The session's episode has been in the one player. Until then (its sheet is up, still loading) there is
    /// nothing to leave, so there is no end to play.
    private var loaded = false
    private var last: Input?

    /// Takes the next moment and answers with the cue to play, if any. The first moment only sets the scene: an
    /// episode already playing when the shell arrives (the first run's hand-over) is not a new start.
    mutating func take(_ input: Input) -> RSessionSound.Cue? {
        defer { last = input }
        guard let last else {
            session = input.presented ?? (input.sounding ? input.held : nil)
            loaded = session != nil && input.held == session
            return nil
        }
        guard input != last else { return nil }
        if let presented = input.presented {
            if presented == session {
                loaded = loaded || input.held == presented
                return nil
            }
            session = presented
            loaded = input.held == presented
            return .start
        }
        guard let session else {
            // no session, no player up: one begins only when an episode starts sounding (the mini player, a ticket)
            guard input.sounding, let held = input.held else { return nil }
            self.session = held
            loaded = true
            return .start
        }
        if input.held == session {
            // closed, paused, ended or failed, and still in the mini player: the same session
            loaded = true
            return nil
        }
        guard loaded else {
            // the player closed before its own episode loaded: whatever the player holds goes on, without a cue
            self.session = input.held
            loaded = input.held != nil
            return nil
        }
        if let held = input.held {
            // another episode took the player: its start, and no end for the one it replaced
            self.session = held
            return .start
        }
        // the episode left the player
        self.session = nil
        loaded = false
        return .end
    }
}

/// The tracker joined to the player and the setting. With the setting off the tracker still follows along, so
/// turning it on mid-session never plays a stale cue.
@MainActor
final class RSessionSoundDriver {
    private(set) var tracker = RSessionSoundTracker()
    private let player: any RSessionSoundPlaying
    private let isOn: () -> Bool

    init(player: any RSessionSoundPlaying = RSessionSoundPlayer.shared, isOn: @escaping () -> Bool = { RSessionSound.isOn() }) {
        self.player = player
        self.isOn = isOn
    }

    func take(_ input: RSessionSoundTracker.Input) {
        guard let cue = tracker.take(input), isOn() else { return }
        player.play(cue)
    }
}
