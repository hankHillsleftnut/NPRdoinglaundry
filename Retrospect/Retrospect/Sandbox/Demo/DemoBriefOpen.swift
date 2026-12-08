//
//  DemoBriefOpen.swift
//  S5 (audit 6 Dec): a tap on today's brief card raised JR-2 drawn "playing" at 00:48 with a clock that never
//  moved. The founder has not picked yet, so both answers sit behind `-DemoBriefOpen today|A|B` and today's
//  behaviour stays the default. In A and B a tap on the card only opens the player and never starts it; the
//  card's own play button starts it in place, and once it has started it is the shell's one mini player (F274).
//  Sandbox: never in a release build.
//
#if DEBUG
import Foundation

enum DemoBriefOpen: String, CaseIterable, Sendable {
    /// Today: JR-2 opens on Paper's still, the pause glyph at 00:48, and nothing moves until it is tapped.
    case today
    /// S5 A: the tap opens the player paused at the start, every time; play is his choice.
    case start = "A"
    /// S5 B: the tap opens the player paused where he left off (the start, the first time), and play pulses once.
    case resume = "B"

    /// The launch argument that picks the option.
    static let flag = "-DemoBriefOpen"

    static let current = parse(ProcessInfo.processInfo.arguments)

    /// An unknown or missing value is today.
    static func parse(_ arguments: [String]) -> DemoBriefOpen {
        guard let index = arguments.firstIndex(of: flag), index + 1 < arguments.count else { return .today }
        return DemoBriefOpen(rawValue: arguments[index + 1]) ?? .today
    }

    /// S5 A, B: the player rests paused, so the tap on the card is not what starts it.
    var opensPaused: Bool {
        self != .today
    }

    /// S5 B: the sheet's play button pulses once when it opens paused.
    var pulsesPlay: Bool {
        self == .resume
    }

    /// The sample player the brief opens on. Today: Paper's still at 00:48. A, B: the same brief, paused at the start.
    @MainActor
    func makePlayback(clock: any Clock<Duration> = ContinuousClock()) -> SamplePlayback {
        guard opensPaused else { return SamplePlayback(scenario: .briefPaperPlaying, clock: clock) }
        let playback = SamplePlayback(scenario: .briefPaperPaused, clock: clock)
        playback.seek(to: 0)
        return playback
    }

    /// The moment before the sheet rises. S5 A: a brief that is not playing goes back to the start (a brief that is
    /// playing is left alone: opening never changes what it is doing). Today and B change nothing.
    @MainActor
    func prepare(_ playback: any Flows.Playback) {
        guard self == .start else { return }
        switch playback.state {
        case .paused, .ended:
            playback.seek(to: 0)
        case .idle, .buffering, .playing, .failed, .offline:
            break
        }
    }

    /// S5 A, B: the shell's mini player shows once the brief has been started: while it plays, and paused part-way.
    /// `position` is read only while paused, so a playing brief's clock never redraws the shell.
    func showsMini(state: Flows.PlaybackState, position: @autoclosure () -> Double) -> Bool {
        guard opensPaused else { return false }
        switch state {
        case .playing, .buffering:
            return true
        case .paused:
            return position() > 0
        case .idle, .ended, .failed, .offline:
            return false
        }
    }
}
#endif
