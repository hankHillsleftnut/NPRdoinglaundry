//
//  RListeningGlow.swift
//  F257: the listening glow behind the voice composer, the founder's final pick from Glow Lab.
//  The lab's "target" engine (D2 "sunset" rebuilt parametrically, F250/F253), copied here for the app
//  (Glow Lab still draws from its own copy): five soft blue lights round the pill, a coral and
//  an amber light above it, a blue halo hugging it, grain on top; behind it a soft shadow; over the
//  pill a little of the glow tinted through (glass) and a rim. The glow is a sibling layer BEHIND the
//  composer, never inside it (F186, F232); only the glass tint and the rim sit over it, as in the lab.
//
//  His exact values are `RListeningGlowStyle.dark` and `.light` (state/references/glow-target-PICK-*.swift),
//  copied without rounding; the two modes are tuned separately and never derived from each other.
//  The live mic level drives what the lab's simulated level drove. DEBUG: `-ListeningGlowLevel <0…1>`
//  holds a simulated level instead (stills and films), exactly as the lab simulates one.
//
import SwiftUI
import UIKit

// MARK: The values

struct RListeningGlowStop: Equatable {
    var hex: String
    var position: Double
}

/// Every value the target engine reads, named as in Glow Lab (GlowLabParams), with the lab's defaults.
struct RListeningGlowStyle: Equatable {
    /// How strongly the voice drives the lights.
    var targetGain = 1.6
    var tCount = 2
    var tSpacing = 1.0
    var tShift = 0.0
    var tLift = 0.0
    var tSize = 1.0
    var tSizeVariation = 0.0
    var tStretch = 1.0
    var tGrowth = 1.0
    var tWarmOpacity = 1.0
    var tCoralHue = 32.0
    var tAmberHue = 72.0
    var tSoftness = 3.4
    var tUseWells = false
    var tPace = 1.0
    var tSway = 1.0
    var tMorph = 0.0
    var tJitter = 0.0
    var tBlue = 1.0
    var tBlueSize = 1.0
    var tHalo = 1.0
    var tAppBlues = true
    var tWarmOnTop = true
    /// The thermal ramp, coolest first (the wells and the non-app blues read it).
    var stops: [RListeningGlowStop] = [
        RListeningGlowStop(hex: "1C6FA6", position: 0),
        RListeningGlowStop(hex: "2F78B5", position: 0.18),
        RListeningGlowStop(hex: "6A5A86", position: 0.36),
        RListeningGlowStop(hex: "B0647A", position: 0.52),
        RListeningGlowStop(hex: "D9725F", position: 0.7),
        RListeningGlowStop(hex: "E58E35", position: 0.86),
        RListeningGlowStop(hex: "E7A51E", position: 1),
    ]
    /// The heat-map master: scales the warm lights' opacity (× 1.5, capped at 1).
    var heatMap = 1.0
    var saturation = 1.0
    var brightness = 0.0
    // the voice
    var attack = 0.12
    var release = 0.3
    var heatCurve = 0.7
    var heatDecay = 0.6
    /// 0 normal, 1 screen, 2 plus lighter, 3 soft light, 4 multiply (the warm lights).
    var blend = 0
    // the glow's place and strength
    var glowOffsetY = -18.0
    var glowOpacity = 1.0
    // texture
    var grain = 0.05
    var grainScale = 1.0
    // the pill
    var glass = 0.88
    var rim = false
    var rimHex = "FFFFFF"
    var rimWidth = 1.0
    var rimOpacity = 0.6
    var rimWobble = 1.2
    var rimWobbleSpeed = 0.6
    /// 0 the rim colour; 1 picks up the lights (coral left, amber right, blue below).
    var rimColourMode = 1
    var rimGlow = true
    var shadow = 0.0
    var shadowRadius = 12.0

    /// F257 founder pick, DARK (Glow Lab, 14 Nov; glow-target-PICK-dark-14nov.swift). Exact, never rounded.
    static let dark: Self = {
        var p = Self()
        p.targetGain = 1.600
        p.tCount = 2; p.tSpacing = 1.000; p.tShift = 0.000; p.tLift = -10.996
        p.tSize = 1.337; p.tSizeVariation = 0.133; p.tStretch = 1.000; p.tGrowth = 3.000
        p.tWarmOpacity = 1.500; p.tCoralHue = 32.000; p.tAmberHue = 72.000; p.tSoftness = 5.117
        p.tUseWells = false; p.tPace = 0.000; p.tSway = 0.000; p.tMorph = 0.000; p.tJitter = 1.824
        p.tBlue = 0.534; p.tBlueSize = 1.000; p.tHalo = 1.000; p.tAppBlues = true; p.tWarmOnTop = true
        p.stops = pickStops
        p.heatMap = 1.000; p.saturation = 1.341; p.brightness = 0.297
        p.attack = 0.188; p.release = 0.300
        p.heatCurve = 0.700; p.heatDecay = 0.010
        p.blend = 0
        p.glowOffsetY = -27.195
        p.glowOpacity = 1.000
        p.grain = 0.375; p.grainScale = 3.000; p.glass = 0.472
        p.rim = true; p.rimHex = "FFFFFF"; p.rimWidth = 1.726; p.rimOpacity = 1.000; p.rimWobble = 0.000
        p.rimWobbleSpeed = 0.000; p.rimColourMode = 1; p.rimGlow = true
        p.shadow = 0.600; p.shadowRadius = 7.249
        return p
    }()

    /// F257 founder pick, LIGHT (Glow Lab, 14 Nov; glow-target-PICK-light-14nov.swift). Exact, never rounded.
    static let light: Self = {
        var p = Self()
        p.targetGain = 1.600
        p.tCount = 2; p.tSpacing = 1.000; p.tShift = 0.000; p.tLift = -10.996
        p.tSize = 1.320; p.tSizeVariation = 0.133; p.tStretch = 1.000; p.tGrowth = 3.000
        p.tWarmOpacity = 1.500; p.tCoralHue = 35.103; p.tAmberHue = 71.540; p.tSoftness = 5.117
        p.tUseWells = false; p.tPace = 0.000; p.tSway = 0.385; p.tMorph = 0.136; p.tJitter = 1.824
        p.tBlue = 0.534; p.tBlueSize = 1.000; p.tHalo = 1.000; p.tAppBlues = true; p.tWarmOnTop = true
        p.stops = pickStops
        p.heatMap = 1.000; p.saturation = 1.533; p.brightness = 0.319
        p.attack = 0.188; p.release = 0.300
        p.heatCurve = 1.461; p.heatDecay = 2.297
        p.blend = 0
        p.glowOffsetY = -19.379
        p.glowOpacity = 0.870
        p.grain = 0.330; p.grainScale = 3.000; p.glass = 0.000
        p.rim = true; p.rimHex = "FFFFFF"; p.rimWidth = 1.486; p.rimOpacity = 0.098; p.rimWobble = 0.000
        p.rimWobbleSpeed = 0.000; p.rimColourMode = 1; p.rimGlow = false
        p.shadow = 0.186; p.shadowRadius = 7.739
        return p
    }()

    /// Both picks' ramp (identical in the two files).
    private static let pickStops = [
        RListeningGlowStop(hex: "1C6FA6", position: 0.000),
        RListeningGlowStop(hex: "2F78B5", position: 0.180),
        RListeningGlowStop(hex: "6A5A86", position: 0.360),
        RListeningGlowStop(hex: "B0647A", position: 0.520),
        RListeningGlowStop(hex: "D9725F", position: 0.700),
        RListeningGlowStop(hex: "E58E35", position: 0.860),
        RListeningGlowStop(hex: "E7A51E", position: 1.000),
    ]

    /// Dark mode gets the dark pick, light mode the light one.
    static func pick(_ scheme: ColorScheme) -> Self {
        scheme == .dark ? dark : light
    }
}

// MARK: The voice

/// One frame of the meter, the same for the backdrop and the glass.
struct RListeningGlowFrame: Equatable {
    var light: CGFloat = 0
    var heat = 0.0
    var time = 0.0
}

/// Smooths the raw level (attack, release) and keeps a slowly decaying held level; its clock runs the lights.
/// heat = held ^ heatCurve; light = min(heat × targetGain, 1).
@MainActor
final class RListeningGlowMeter {
    private var value = 0.0
    private var held = 0.0
    private var last: Date?
    private var wasListening = false
    private(set) var started: Date?
    private(set) var clock = 0.0
    private(set) var level = 0.0
    private(set) var heat = 0.0
    private(set) var light: CGFloat = 0

    /// One frame: the smoothed level and the held level (the lab's GlowLabMeter.step, verbatim).
    static func follow(value: inout Double, held: inout Double, raw: Double, dt: Double, style: RListeningGlowStyle) {
        let tau = max(raw > value ? style.attack : style.release, 0.01)
        value += (raw - value) * (1 - exp(-dt / tau))
        held = max(value, held * exp(-dt / max(style.heatDecay, 0.01)))
    }

    static func heat(held: Double, style: RListeningGlowStyle) -> Double {
        pow(min(max(held, 0), 1), max(style.heatCurve, 0.1))
    }

    static func light(heat: Double, style: RListeningGlowStyle) -> CGFloat {
        CGFloat(min(heat * style.targetGain, 1))
    }

    /// The lab's simulated voice: a held level with a quick 9 Hz shimmer.
    static func simulated(_ level: Double, elapsed: Double) -> Double {
        level * (0.8 + 0.2 * sin(elapsed * 9))
    }

    func step(raw: Double, at now: Date, style: RListeningGlowStyle) {
        if started == nil {
            started = now
        }
        // a stale date (a paused timeline run again) is no step, never a step backwards
        let dt = max(min(now.timeIntervalSince(last ?? now), 0.1), 0)
        last = now
        Self.follow(value: &value, held: &held, raw: min(raw, 1), dt: dt, style: style)
        clock += dt
        level = value
        heat = Self.heat(held: held, style: style)
        light = Self.light(heat: heat, style: style)
    }

    /// A new turn starts from silence. The clock runs on, so the lights don't jump back to their start.
    func reset() {
        value = 0
        held = 0
        last = nil
        started = nil
        level = 0
        heat = 0
        light = 0
    }

    /// One frame for both layers. A turn's first frame resets the meter; off, it does not follow the
    /// level (that may be Retro's voice) and keeps its last frame for the fade out.
    func frame(listening: Bool, raw: Double, at now: Date, style: RListeningGlowStyle) -> RListeningGlowFrame {
        if listening, !wasListening {
            reset()
        }
        wasListening = listening
        if listening {
            step(raw: raw, at: now, style: style)
        }
        return RListeningGlowFrame(light: light, heat: heat, time: clock)
    }
}

// MARK: Live, behind the composer

/// The composer's listening glow, live: the backdrop behind it and the glass and rim over it. One
/// timeline steps the one meter once a frame and hands the same frame to both layers, with the pick
/// for the colour scheme.
struct RListeningGlowModifier: ViewModifier {
    let isOn: Bool
    let level: () -> Double?

    @State private var meter = RListeningGlowMeter()
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    #if DEBUG
    /// `-ListeningGlowLevel <0…1>`: a held, simulated level for stills and films (the lab's simulate).
    private static let simulated: Double? = UserDefaults.standard.object(forKey: "ListeningGlowLevel") == nil
        ? nil : UserDefaults.standard.double(forKey: "ListeningGlowLevel")
    #endif

    func body(content: Content) -> some View {
        let style = RListeningGlowStyle.pick(scheme)
        TimelineView(.animation(paused: !isOn)) { context in
            let frame = meter.frame(listening: isOn, raw: raw(at: context.date), at: context.date, style: style)
            content
                .background {
                    layer { pill in
                        RListeningGlowBackdrop(style: style, pill: pill, light: frame.light, time: frame.time, still: reduceMotion)
                    }
                }
                .overlay {
                    layer { pill in
                        RListeningGlowGlass(
                            style: style, pill: pill, light: frame.light, heat: frame.heat, time: frame.time, still: reduceMotion
                        )
                    }
                }
        }
    }

    /// One of the two layers, the pill's size; nothing is drawn (or cached) for an empty first layout.
    private func layer(@ViewBuilder _ glow: @escaping (CGSize) -> some View) -> some View {
        GeometryReader { geometry in
            if geometry.size.width > 0, geometry.size.height > 0 {
                glow(geometry.size)
            }
        }
        .opacity(isOn ? 1 : 0)
        .animation(RMotion.standard(RNumber.motionDurationSlow), value: isOn)
    }

    private func raw(at date: Date) -> Double {
        #if DEBUG
        if let simulated = Self.simulated {
            return RListeningGlowMeter.simulated(simulated, elapsed: date.timeIntervalSince(meter.started ?? date))
        }
        #endif
        return level() ?? 0
    }
}

extension View {
    /// F257: the listening glow behind this composer while `isOn`, driven by `level` (0…1, read every frame).
    func rListeningGlow(_ isOn: Bool, level: @escaping () -> Double?) -> some View {
        modifier(RListeningGlowModifier(isOn: isOn, level: level))
    }
}
