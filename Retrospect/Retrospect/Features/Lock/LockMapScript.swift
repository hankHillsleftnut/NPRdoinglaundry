//
//  LockMapScript.swift
//  F570 (the Face ID lock, B1 · glide): the lock's story as numbers. Each value the map draws from is one spring
//  that is re-aimed at each moment (the page lands, Face ID starts, a miss, "try again", yes), keeping its position
//  and speed, so yes can come at any moment and the map goes on from wherever it is. `sample(at:)` is a pure
//  function of time: the display link asks it once a frame and nothing else has a clock.
//
//  The camera's travel is a spring chasing a spring (`RSpringChase`): at yes the lead jumps ahead on a fast spring
//  and the camera follows on a slower one, which starts it with no kick. The numbers are the picked film's
//  (pipeline/plans/faceid-lock-3dec/b1-final/scene-b1.js) and live in `RMotion.Lock`.
//
import Foundation

struct LockMapScript: Equatable {
    /// Everything the map is drawn from, at one moment.
    struct Sample: Equatable {
        /// How far the camera has travelled into the map: 0 at rest, `LockMapScript.through` once it is through.
        var travel = 0.0
        /// The orbs' colour: 0 asleep, `stirring` while Face ID looks, 1 awake.
        var waking = 0.0
        /// "You": 1 lit, 0 unlit (a miss).
        var lit = 1.0
        /// The whole map's opacity: fading in on a launch, and out at yes under Reduce Motion.
        var presence = 1.0
        /// Round 5 (F627): the name under the web, 1 there, 0 gone. It lands with the map and leaves on its own
        /// clock from yes (`RMotion.Lock.nameOut`), whatever the camera does.
        var name = 1.0
        /// Its blur as it leaves, in points (none when the map dissolves: Reduce Motion and the quick path).
        var nameBlur = 0.0
    }

    /// The camera starts this far back on a launch and settles to 0 as the page lands.
    static let back = -0.24 // literal-ok: F570 B1 landing drift, camera-travel units
    /// The creep while Face ID looks.
    static let creep = 0.06 // literal-ok: F570 B1 creep (STABILITY 13)
    /// The whole travel at yes: past the outer ring (1.0) and the inner ring (1.5), up to "you" (2.2).
    static let through = 2.05 // literal-ok: F570 B1 total travel
    /// The orbs' colour while Face ID looks.
    static let stirring = 0.28 // literal-ok: F570 B1 waking while scanning
    /// The journal's words are released as the inner ring passes the camera.
    static let wordsAt = LockMapLayout.innerDepth
    /// The light has gone: nothing of the map is left to draw, and the lock's window can go.
    static let goneAt = 1.87 // literal-ok: F570 B1, the light is under 0.3% from here
    /// The name's blur as it leaves, at its most (round 5: 4 × (1 − its opacity)).
    static let nameBlur = 4.0 // literal-ok: round 5 BUILD-SPEC §4, the name out

    /// Reduce Motion: no drift, no creep, no travel. Colour still changes; at yes the map dissolves.
    let reduceMotion: Bool
    private var camera: RSpringChase
    private var waking = RSpringTrack(at: 0)
    private var lit = RSpringTrack(at: 1)
    /// When the map began to fade in (a launch); nil when it was already in place (a return).
    private var landedAt: Double?
    /// When yes came.
    private(set) var openedAt: Double?
    private var scanned = false
    /// At yes the map dissolves where it is and does not travel: under Reduce Motion, and on the quick path
    /// (F614), where the page under the lock dissolves in as the map dissolves out. Set at yes.
    private var dissolves: Bool

    /// The lock is up at `time`. A launch lands (the map fades in and drifts forward); a return is already in place.
    init(at time: Double, launch: Bool, reduceMotion: Bool) {
        self.reduceMotion = reduceMotion
        dissolves = reduceMotion
        let drifts = launch && !reduceMotion
        camera = RSpringChase(at: drifts ? Self.back : 0, response: RMotion.Lock.follow)
        if drifts {
            camera.aim(at: 0, response: RMotion.Lock.leadLand, time: time)
        }
        landedAt = launch ? time : nil
    }

    /// Face ID starts (by itself, or from "try again"): the camera creeps and the orbs stir. `creeps` is false on a
    /// phone that asks with the passcode: the system's page covers the map, so nothing moves under it.
    mutating func scan(at time: Double, creeps: Bool = true) {
        guard openedAt == nil else { return }
        if creeps, !reduceMotion {
            camera.aim(at: Self.creep, response: RMotion.Lock.leadCreep, time: time)
        }
        // the first look stirs slowly; after a miss the map comes back a little quicker, and "you" lights again
        waking.aim(at: Self.stirring, response: scanned ? RMotion.Lock.wakeRetry : RMotion.Lock.wake, time: time)
        if lit.target < 1 {
            lit.aim(at: 1, response: RMotion.Lock.relit, time: time)
        }
        scanned = true
    }

    /// A miss, or the prompt put away: the map goes back to sleep and "you" goes unlit. It does not travel back.
    mutating func miss(at time: Double) {
        guard openedAt == nil else { return }
        waking.aim(at: 0, response: RMotion.Lock.wakeMiss, time: time)
        lit.aim(at: 0, response: RMotion.Lock.unlit, time: time)
    }

    /// r5.1 §6: Face ID was put away because the app left. Out of sight, the map goes back to a fresh lock at once,
    /// with nothing to animate (lit, asleep, the camera in place), so the return starts looking from rest.
    mutating func rest() {
        guard openedAt == nil else { return }
        camera = RSpringChase(at: 0, response: RMotion.Lock.follow)
        waking = RSpringTrack(at: 0)
        lit = RSpringTrack(at: 1)
        landedAt = nil
        scanned = false
    }

    /// Yes: the orbs wake, the mark lights, and the camera goes through the map. `quick` (F614, the quick
    /// path): the map leaves as it does under Reduce Motion, one 160 ms dissolve where it stands, so it is gone
    /// as the page under it arrives and never passes over a page that is already there.
    mutating func yes(at time: Double, quick: Bool = false) {
        guard openedAt == nil else { return }
        openedAt = time
        dissolves = reduceMotion || quick
        waking.aim(at: 1, response: RMotion.Lock.wakeYes, time: time)
        if lit.target < 1 {
            lit.aim(at: 1, response: RMotion.Lock.relit, time: time)
        }
        if !dissolves {
            camera.aim(at: Self.through, response: RMotion.Lock.leadYes, follower: RMotion.Lock.followYes, time: time)
        }
    }

    func sample(at time: Double) -> Sample {
        var landed = 1.0
        if let landedAt {
            landed = LockMapLayout.smoothstep((time - landedAt) / RMotion.Lock.land)
        }
        var presence = landed
        var leaving = 1.0
        if let openedAt {
            if dissolves {
                presence *= 1 - LockMapLayout.smoothstep((time - openedAt) / RMotion.Lock.reducedFade)
            }
            // the name: (1 − smoothstep(t / 0.14))², 37% at 60 ms, 4% at 100 ms, under 2% at 108 ms, gone at 140 ms
            let left = 1 - LockMapLayout.smoothstep((time - openedAt) / RMotion.Lock.nameOut)
            leaving = left * left
        }
        return Sample(
            travel: camera.value(at: time),
            waking: min(max(waking.value(at: time), 0), 1),
            lit: min(max(lit.value(at: time), 0), 1),
            presence: presence,
            name: leaving * landed,
            nameBlur: dissolves ? 0 : Self.nameBlur * (1 - leaving)
        )
    }

    /// The camera's speed, in travel a second.
    func speed(at time: Double) -> Double {
        camera.velocity(at: time)
    }

    /// When the journal's words are released: as the inner ring passes the camera, or, under Reduce Motion, 60 ms
    /// after yes. Nil before yes.
    var wordsReleaseAt: Double? {
        guard let openedAt else { return nil }
        if dissolves {
            return openedAt + RMotion.Lock.reducedDelay
        }
        return camera.crossing(of: Self.wordsAt, after: openedAt)
    }

    /// When the last of the map has gone and the lock's window can go. Nil before yes.
    var goneAt: Double? {
        guard let openedAt else { return nil }
        if dissolves {
            return openedAt + RMotion.Lock.reducedFade
        }
        return camera.crossing(of: Self.goneAt, after: openedAt)
    }

    /// Nothing is moving at `time`: the display link can stop until the next moment.
    func isAtRest(at time: Double) -> Bool {
        if let landedAt, time - landedAt < RMotion.Lock.land {
            return false
        }
        if dissolves, let openedAt, time - openedAt < RMotion.Lock.reducedFade {
            return false
        }
        if let openedAt, time - openedAt < RMotion.Lock.nameOut {
            return false
        }
        return camera.isSettled(at: time) && waking.isSettled(at: time) && lit.isSettled(at: time)
    }
}
