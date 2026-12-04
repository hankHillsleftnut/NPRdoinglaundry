//
//  LockArrivalPace.swift
//  F614 (founder, 3 Dec): the arrival after Face ID "should always feel like that ... unless they're in a scenario
//  in which like they need to access it quickly and the animation gets in their way". This file is that
//  calibration alone, with no system calls, so it can be tested: what is known at yes (`LockArrivalCue`), the
//  rule that makes an unlock a quick one (`LockQuickRule`), and the pace that follows (`LockArrivalPace`).
//
//  The whoosh is the default. The quick path is the Reduce Motion arrival (one 160 ms dissolve, 60 ms after
//  yes, no travel and no stagger), so it adds no curve of its own. Reduce Motion always has that dissolve; and
//  a touch during any arrival finishes it (`LockHandoff.hurry`).
//
import Foundation

/// How the page under the lock arrives.
enum LockArrivalPace: Equatable {
    /// The whoosh: the page's pieces settle in from depth one after another, then its furniture develops.
    case full
    /// The quick path: everything dissolves in together, at once.
    case short

    /// When the last part of an arrival has landed, in seconds from the page's release: the last piece's delay
    /// (or the title's) and two responses of its spring, by when a critically damped spring is within
    /// `LockArrivalLook.landed` of its place. Until then a touch can still hurry the arrival.
    func lands(after delay: Double) -> Double {
        switch self {
        case .full:
            let lines = RMotion.Lock.lineStagger * Double(RMotion.Lock.lineStaggerCap) + 2 * RMotion.Lock.line
            let furniture = RMotion.Lock.titleDelay + 2 * RMotion.Lock.furniture
            return max(0, delay) + max(lines, furniture)
        case .short:
            return max(0, delay) + RMotion.Lock.reducedFade
        }
    }
}

/// What is known at yes about why the person is opening the app.
struct LockArrivalCue: Equatable {
    /// They asked for something on the way in: a notification, a widget, a Live Activity, a link, a shortcut or
    /// the Control. What they asked for is the point; the app's arrival is not.
    var asked = false
    /// Something is playing or being recorded: they have come back to the player (or to stop a recording).
    var soundLive = false
    /// Seconds away before this yes (in the background, then on the lock page: `LockQuickRule.away`); nil on a launch.
    var away: TimeInterval?
}

/// Why an unlock takes the quick path. In order: the first that holds is the reason.
enum LockQuickRule: Equatable, CaseIterable {
    /// Opened from a notification, a widget, a Live Activity, a link, a shortcut or the Control.
    case asked
    /// Audio is playing or a thought is being recorded.
    case soundLive
    /// Back within `sameVisitWindow` of leaving: a flick to another app and back.
    case sameVisit

    /// The longest time away that is still the same visit. Ten seconds is the classic limit for holding
    /// attention on one task (Nielsen's response-time limits); a round trip to copy a code or answer a message
    /// fits inside it, and the person saw the whoosh seconds ago. Past it the visit is a new one and the whoosh
    /// is what brings them in.
    static let sameVisitWindow: TimeInterval = 10 // literal-ok: F614 seconds

    /// The time away a visit is judged by: the time in the background and the time then spent on the lock page
    /// before yes. A prompt put away and a lock page left sitting is not a flick back, however short the trip was.
    static func away(_ background: TimeInterval?, waitedOnLock: TimeInterval) -> TimeInterval? {
        background.map { $0 + max(0, waitedOnLock) }
    }

    static func rule(for cue: LockArrivalCue) -> LockQuickRule? {
        if cue.asked {
            return .asked
        }
        if cue.soundLive {
            return .soundLive
        }
        if let away = cue.away, away < sameVisitWindow {
            return .sameVisit
        }
        return nil
    }
}

extension LockArrivalPace {
    /// The whoosh, unless a quick rule holds.
    static func pace(for cue: LockArrivalCue) -> LockArrivalPace {
        LockQuickRule.rule(for: cue) == nil ? .full : .short
    }
}
