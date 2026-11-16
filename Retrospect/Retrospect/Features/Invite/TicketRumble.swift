//
//  TicketRumble.swift
//  PI2.1: the soft rumble in the hand while the ticket prints (a continuous Core Haptics event,
//  intensity 0.25, sharpness 0.1) that stops when the print lands. Silent on hardware without
//  haptics (the simulator) and never throws: a haptic that can't play is simply not felt.
//
import CoreHaptics
import Foundation

@MainActor
final class TicketRumble {
    private var engine: CHHapticEngine?
    private var player: (any CHHapticAdvancedPatternPlayer)?

    /// The print takes about 2.5 s from first line to landing, with the rumble's own decay.
    private static let duration: TimeInterval = 2.5

    func start() {
        guard CHHapticEngine.capabilitiesForHardware().supportsHaptics else { return }
        do {
            let engine = try CHHapticEngine()
            try engine.start()
            let event = CHHapticEvent(
                eventType: .hapticContinuous,
                parameters: [
                    CHHapticEventParameter(parameterID: .hapticIntensity, value: 0.25),
                    CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.1),
                ],
                relativeTime: 0, duration: Self.duration
            )
            let player = try engine.makeAdvancedPlayer(with: CHHapticPattern(events: [event], parameters: []))
            try player.start(atTime: CHHapticTimeImmediate)
            self.engine = engine
            self.player = player
        } catch {
            stop()
        }
    }

    func stop() {
        try? player?.stop(atTime: CHHapticTimeImmediate)
        engine?.stop()
        player = nil
        engine = nil
    }
}

/// Proto F214: the ticket rising after the tear. A soft "whoosh": one continuous event whose intensity
/// swells and fades and whose sharpness rises with the move, then a soft tap as the stub lands and the
/// page settles. Same rules as the rumble: silent without haptic hardware, never throws.
///
///     t (s)        0.00   0.12   0.30   0.42   0.44
///     intensity    0.08 → 0.26 → 0.18 → 0.00            (continuous, 0.42 s)
///     sharpness    0.10 → 0.20 → 0.32 → 0.36
///     transient                                  0.32 / 0.20   (the landing)
@MainActor
final class TicketWhoosh {
    private var engine: CHHapticEngine?

    static let duration: TimeInterval = 0.42 // literal-ok: matches the page's rise (motion slow + settle)

    func play() {
        guard CHHapticEngine.capabilitiesForHardware().supportsHaptics else { return }
        do {
            let engine = try engine ?? CHHapticEngine()
            if self.engine == nil {
                engine.isAutoShutdownEnabled = true
                self.engine = engine
            }
            try engine.start()
            let swell = CHHapticEvent(
                eventType: .hapticContinuous,
                parameters: [
                    CHHapticEventParameter(parameterID: .hapticIntensity, value: 1),
                    CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.1),
                ],
                relativeTime: 0, duration: Self.duration
            )
            let land = CHHapticEvent(
                eventType: .hapticTransient,
                parameters: [
                    CHHapticEventParameter(parameterID: .hapticIntensity, value: 0.32),
                    CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.2),
                ],
                relativeTime: Self.duration + 0.02 // literal-ok: just after the swell ends
            )
            let intensity = CHHapticParameterCurve(parameterID: .hapticIntensityControl, controlPoints: [
                .init(relativeTime: 0, value: 0.08), .init(relativeTime: 0.12, value: 0.26),
                .init(relativeTime: 0.30, value: 0.18), .init(relativeTime: Self.duration, value: 0),
            ], relativeTime: 0)
            let sharpness = CHHapticParameterCurve(parameterID: .hapticSharpnessControl, controlPoints: [
                .init(relativeTime: 0, value: 0), .init(relativeTime: 0.12, value: 0.1),
                .init(relativeTime: 0.30, value: 0.22), .init(relativeTime: Self.duration, value: 0.26),
            ], relativeTime: 0)
            let pattern = try CHHapticPattern(events: [swell, land], parameterCurves: [intensity, sharpness])
            try engine.makePlayer(with: pattern).start(atTime: CHHapticTimeImmediate)
        } catch {
            engine = nil
        }
    }
}
