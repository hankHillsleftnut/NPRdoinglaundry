//
//  ShellSwipeTrace.swift
//  F568: the swipe between pages, readable in Instruments. Two signpost intervals, "tab swipe drag" (finger down
//  and owning the strip, to its lift) and "tab swipe settle" (the lift to the pages at rest), so the hitch and
//  SwiftUI tracks can be read against exactly the frames that matter (as `RSheetCardDrag.signposter` does for a
//  sheet's rise). Signposts cost nothing while nobody records.
//
//  Debug builds only, and only when launched with `-ShellPerfProbe YES`: a count of how often each named body
//  ran and the main thread's frame pacing over the drag and over the settle, written as one JSON line per swipe to
//  the log and to `tmp/shell-perf.jsonl`. Nothing is drawn and no screen is added (F474); a release build has
//  none of it.
//
import os
import QuartzCore
import SwiftUI

@MainActor
final class ShellSwipeTrace {
    static let signposter = OSSignposter(subsystem: "com.shauryanarang.Retrospect", category: "swipe")

    private var drag: OSSignpostIntervalState?
    private var settle: OSSignpostIntervalState?

    /// The finger has the strip.
    func dragBegan() {
        landed()
        drag = Self.signposter.beginAnimationInterval("tab swipe drag")
        #if DEBUG
        ShellPerfProbe.shared?.begin(.drag)
        #endif
    }

    /// The finger lifted (or a tap asked for a turn): the pages are on their spring.
    func released() {
        if let drag {
            Self.signposter.endInterval("tab swipe drag", drag)
            self.drag = nil
        }
        if settle == nil {
            settle = Self.signposter.beginAnimationInterval("tab swipe settle")
        }
        #if DEBUG
        ShellPerfProbe.shared?.begin(.settle)
        #endif
    }

    /// The strip has reached its landing page: what follows (the tab changing) is work at rest, not motion.
    func atRest() {
        if let settle {
            Self.signposter.endInterval("tab swipe settle", settle)
            self.settle = nil
        }
        #if DEBUG
        ShellPerfProbe.shared?.begin(.rest)
        #endif
    }

    /// The pages are at rest.
    func landed() {
        if let drag {
            Self.signposter.endInterval("tab swipe drag", drag)
            self.drag = nil
        }
        if let settle {
            Self.signposter.endInterval("tab swipe settle", settle)
            self.settle = nil
        }
        #if DEBUG
        ShellPerfProbe.shared?.finish()
        #endif
    }
}

/// Counts one run of a view's body for the debug probe. Compiles to nothing in a release build.
@inline(__always)
@MainActor
func shellPerfBody(_ name: @autoclosure () -> String) {
    #if DEBUG
    ShellPerfProbe.shared?.count(name())
    #endif
}

#if DEBUG
/// The debug probe: body runs and main-thread frame pacing per phase of a swipe.
@MainActor
final class ShellPerfProbe: NSObject {
    enum Phase: String {
        case drag, settle, rest
    }

    /// Nil unless the launch asked for it, so an ordinary debug run pays one nil check per body.
    static let shared: ShellPerfProbe? = UserDefaults.standard.bool(forKey: "ShellPerfProbe") ? ShellPerfProbe() : nil

    private struct Sample {
        var bodies: [String: Int] = [:]
        var intervals: [Double] = []
        /// Time the main thread spent awake (its run loop out of its wait), and the longest single stretch.
        var busy: Double = 0
        var longest: Double = 0
        /// The first stretches of the phase, in order: the frame a state change lands on.
        var first: [Double] = []
        var budget: Double = 0
        var started: CFTimeInterval = 0
        var ended: CFTimeInterval = 0
    }

    private static let log = Logger(subsystem: "com.shauryanarang.Retrospect", category: "swipe-probe")
    private var phase: Phase?
    private var samples: [Phase: Sample] = [:]
    private var link: CADisplayLink?
    private var last: CFTimeInterval?
    private var swipe = 0
    private var woke: CFTimeInterval?
    private var observer: CFRunLoopObserver?

    func count(_ name: String) {
        guard let phase else { return }
        samples[phase, default: Sample()].bodies[name, default: 0] += 1
    }

    func begin(_ next: Phase) {
        let now = CACurrentMediaTime()
        if let phase {
            samples[phase]?.ended = now
        } else {
            samples = [:]
            let link = CADisplayLink(target: self, selector: #selector(tick))
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120) // literal-ok: ProMotion
            link.add(to: .main, forMode: .common)
            self.link = link
            watchRunLoop()
        }
        phase = next
        last = nil
        var sample = samples[next] ?? Sample()
        sample.started = now
        samples[next] = sample
    }

    func finish() {
        guard let phase else { return }
        samples[phase]?.ended = CACurrentMediaTime()
        self.phase = nil
        link?.invalidate()
        link = nil
        if let observer {
            CFRunLoopRemoveObserver(CFRunLoopGetMain(), observer, .commonModes)
            self.observer = nil
        }
        swipe += 1
        var line: [String: Any] = ["swipe": swipe]
        for (phase, sample) in samples {
            line[phase.rawValue] = Self.summary(sample)
        }
        guard let data = try? JSONSerialization.data(withJSONObject: line, options: [.sortedKeys]),
              let text = String(data: data, encoding: .utf8) else { return }
        Self.log.notice("\(text, privacy: .public)")
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("shell-perf.jsonl")
        if let handle = try? FileHandle(forWritingTo: file) {
            handle.seekToEndOfFile()
            handle.write(Data((text + "\n").utf8))
            try? handle.close()
        } else {
            try? Data((text + "\n").utf8).write(to: file)
        }
    }

    /// Main-thread time: from the run loop waking to its next wait, Core Animation's commit included (this
    /// observer runs after it).
    private func watchRunLoop() {
        woke = CACurrentMediaTime()
        let activities = CFRunLoopActivity.afterWaiting.rawValue | CFRunLoopActivity.beforeWaiting.rawValue
        let observer = CFRunLoopObserverCreateWithHandler(nil, activities, true, CFIndex.max) { [weak self] _, activity in
            MainActor.assumeIsolated {
                guard let self else { return }
                let now = CACurrentMediaTime()
                if activity == .afterWaiting {
                    self.woke = now
                } else if let woke = self.woke, let phase = self.phase, var sample = self.samples[phase] {
                    sample.busy += now - woke
                    sample.longest = max(sample.longest, now - woke)
                    if sample.first.count < 4 { // literal-ok: the phase's opening frames
                        sample.first.append(((now - woke) * 100_000).rounded() / 100) // literal-ok: ms, two places
                    }
                    self.samples[phase] = sample
                    self.woke = nil
                }
            }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
        self.observer = observer
    }

    @objc private func tick(_ link: CADisplayLink) {
        guard let phase else { return }
        let budget = link.targetTimestamp - link.timestamp
        if let last {
            samples[phase]?.intervals.append(link.timestamp - last)
        }
        samples[phase]?.budget = budget
        last = link.timestamp
    }

    /// Frames, the display's frame time, the worst gap between two frames, and hitch time (the time frames ran
    /// over their slot) per second, all in milliseconds.
    private static func summary(_ sample: Sample) -> [String: Any] {
        let budget = sample.budget
        let over = sample.intervals.map { max(0, $0 - budget * 1.5) > 0 ? $0 - budget : 0 } // literal-ok: half a frame late
        let seconds = max(sample.ended - sample.started, 0.001) // literal-ok: never divide by zero
        let milli = 1000.0 // literal-ok: seconds to ms
        return [
            "bodies": sample.bodies,
            "frames": sample.intervals.count,
            "mainMsPerFrame": (sample.busy * milli / Double(max(sample.intervals.count, 1)) * 100).rounded() / 100,
            "mainLongestMs": (sample.longest * milli * 100).rounded() / 100,
            "mainFirstMs": sample.first,
            "frameMs": (budget * milli * 100).rounded() / 100,
            "worstMs": ((sample.intervals.max() ?? 0) * milli * 100).rounded() / 100,
            "late": over.count(where: { $0 > 0 }),
            "hitchMsPerS": (over.reduce(0, +) * milli / seconds * 100).rounded() / 100,
            "seconds": (seconds * 100).rounded() / 100,
        ]
    }
}
#endif
