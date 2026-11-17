//
//  RSessionSoundTests.swift
//  F382: the session cues. Which cue plays when, never two starts for one session, and the settings switch.
//
import Foundation
@testable import Retrospect
import Testing

@MainActor
struct RSessionSoundTests {
    private typealias Input = RSessionSoundTracker.Input

    private final class Counter: RSessionSoundPlaying {
        var played: [RSessionSound.Cue] = []
        func play(_ cue: RSessionSound.Cue) {
            played.append(cue)
        }
    }

    /// Walks the moments in order and gives back every cue asked for. The tracker starts on an empty scene.
    private func cues(_ moments: [Input]) -> [RSessionSound.Cue] {
        var tracker = RSessionSoundTracker()
        _ = tracker.take(Input())
        return moments.compactMap { tracker.take($0) }
    }

    @Test("the player opens: start, once, however the load goes; it closes paused: end")
    func openAndClose() {
        #expect(cues([
            Input(presented: "a"),
            Input(presented: "a", held: "a", sounding: true), // buffering
            Input(presented: "a", held: "a", sounding: false), // loaded, paused
            Input(presented: "a", held: "a", sounding: true), // playing
            Input(presented: "a", held: "a", sounding: false), // the person pauses
            Input(held: "a", sounding: false), // and closes
        ]) == [.start, .end])
    }

    @Test("closing while it plays hands the session to the mini player: no end, and opening it again is not a start")
    func miniToFullIsTheSameSession() {
        #expect(cues([
            Input(presented: "a"),
            Input(presented: "a", held: "a", sounding: true),
            Input(held: "a", sounding: true), // closed, still playing
            Input(held: "a", sounding: false), // paused from the mini player
            Input(held: "a", sounding: true), // resumed there
            Input(presented: "a", held: "a", sounding: true), // the mini player opens the full player
            Input(held: "a", sounding: true),
            Input(presented: "a", held: "a", sounding: true),
        ]) == [.start])
    }

    @Test("switching episodes plays start once, and no end in between")
    func switching() {
        #expect(cues([
            Input(presented: "a"),
            Input(presented: "a", held: "a", sounding: true),
            Input(held: "a", sounding: true),
            Input(presented: "b", held: "a", sounding: true), // b's player opens over a's audio
            Input(presented: "b", held: "b", sounding: true),
            Input(presented: "b", held: "b", sounding: false),
            Input(presented: "b", held: "b", sounding: true),
        ]) == [.start, .start])
    }

    @Test("a play from outside the player (a ticket, the mini player after a close) starts a session; unloading ends it")
    func playedFromATap() {
        #expect(cues([
            Input(held: "a", sounding: true), // the ticket's play: buffering
            Input(held: "a", sounding: false), // loaded
            Input(held: "a", sounding: true), // playing
            Input(), // signed out, or a brief took the player
        ]) == [.start, .end])
        // closed while paused ended it; play on the mini player is a new start
        #expect(cues([
            Input(presented: "a"),
            Input(presented: "a", held: "a", sounding: false),
            Input(held: "a", sounding: false),
            Input(held: "a", sounding: true),
        ]) == [.start, .end, .start])
    }

    @Test("a loaded, silent episode alone is no session; nothing ends twice")
    func quietMoments() {
        #expect(cues([Input(held: "a", sounding: false), Input()]).isEmpty)
        #expect(cues([Input(presented: "a"), Input(), Input(), Input(held: "a", sounding: false)]) == [.start, .end])
        // the player closed before its own episode loaded, over another that plays on: no cue for the old one
        #expect(cues([
            Input(held: "a", sounding: true),
            Input(presented: "b", held: "a", sounding: true),
            Input(held: "a", sounding: true),
        ]) == [.start, .start])
    }

    @Test("an episode already playing when the shell arrives is not a start; closing it later is still an end")
    func firstMomentSetsTheScene() {
        var tracker = RSessionSoundTracker()
        #expect(tracker.take(Input(held: "a", sounding: true)) == nil)
        #expect(tracker.session == "a")
        #expect(tracker.take(Input(presented: "a", held: "a", sounding: true)) == nil)
        #expect(tracker.take(Input(presented: "a", held: "a", sounding: false)) == nil)
        #expect(tracker.take(Input(held: "a", sounding: false)) == .end)
        #expect(tracker.session == nil)
    }

    @Test("what the app holds becomes the tracker's moment: episodes only, sounding while playing or buffering")
    func inputFromTheApp() {
        let episode = Flows.PlaybackItem(id: "e1", kind: .episode, title: "t", parts: [], durationSeconds: nil)
        let brief = Flows.PlaybackItem(id: "b1", kind: .brief, title: "t", parts: [], durationSeconds: nil)
        #expect(Input(sheet: .episode(id: "e1"), item: nil, state: .idle) == Input(presented: "e1"))
        #expect(Input(sheet: nil, item: episode, state: .playing) == Input(held: "e1", sounding: true))
        #expect(Input(sheet: nil, item: episode, state: .buffering) == Input(held: "e1", sounding: true))
        #expect(Input(sheet: nil, item: episode, state: .paused) == Input(held: "e1"))
        #expect(Input(sheet: nil, item: episode, state: .ended) == Input(held: "e1"))
        #expect(Input(sheet: nil, item: episode, state: .idle) == Input())
        #expect(Input(sheet: .brief(id: "b1"), item: brief, state: .playing) == Input())
    }

    @Test("interface sounds: on by default; off plays nothing, and turning it on mid-session plays no stale start")
    func settingsSwitch() throws {
        let defaults = try #require(UserDefaults(suiteName: "F382.sounds.\(UUID().uuidString)"))
        #expect(RSessionSound.isOn(in: defaults))
        defaults.set(false, forKey: RSessionSound.settingKey)
        #expect(!RSessionSound.isOn(in: defaults))

        let counter = Counter()
        let driver = RSessionSoundDriver(player: counter) { RSessionSound.isOn(in: defaults) }
        driver.take(Input())
        driver.take(Input(presented: "a"))
        #expect(counter.played.isEmpty)
        #expect(driver.tracker.session == "a")
        defaults.set(true, forKey: RSessionSound.settingKey)
        driver.take(Input(presented: "a", held: "a", sounding: true))
        #expect(counter.played.isEmpty)
        driver.take(Input(presented: "a", held: "a", sounding: false))
        driver.take(Input(held: "a", sounding: false))
        #expect(counter.played == [.end])
    }

    @Test("every cue of every variant is in the app, and the default is one constant")
    func files() {
        #expect(RSessionSound.fileName(.start) == "session-start-\(RSessionSound.variant.rawValue)")
        for variant in RSessionSound.Variant.allCases {
            for cue in RSessionSound.Cue.allCases {
                #expect(RSessionSound.url(cue, variant: variant) != nil, "\(RSessionSound.fileName(cue, variant: variant)).caf")
            }
        }
    }
}
