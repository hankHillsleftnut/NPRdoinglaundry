//
//  RInkBleed.swift
//  F505 / F507 (founder's pick, B "bleed, then sharpen" in Hedvig, "a bit more"): Retro's new words land a little
//  over-inked and dry to the reading weight. Hedvig has no weight axis, so the thickness is the same letters drawn
//  a hair outward (an outline stroke that changes no width, so nothing reflows): 0.75 pt settling to 0 over 560 ms,
//  with a 0.55 pt softness gone in the first 280 ms; the words show over the first 80 ms. Only the new words bleed;
//  words already dry stay still. Reduce Motion: no bleed, the words just appear.
//
import SwiftUI

/// Marks the words that have just arrived (`RInkBleed` bleeds only these, and every word while a line lands).
struct RInkFresh: TextAttribute {}

/// Draws a text with its new words wet. `arrival` is the whole text landing (0 wet to 1 dry); `fresh` is the words
/// marked `RInkFresh`, after a change of text.
struct RInkBleed: TextRenderer {
    var arrival: CGFloat = 1
    var fresh: CGFloat = 1

    /// The stroke at landing ("a bit more"): 0.75 pt, half each side of the outline.
    static let stroke: CGFloat = 0.75 // literal-ok: F507 "a bit more" bleed, stream prototype final.js
    /// F546 (founder, 3 Dec: "The text should be thicker and a little bit more inky"): dry ink keeps this much
    /// extra weight at rest, so Retro's serif reads heavier than Hedvig's regular; the bleed lands on top of it.
    static let rest: CGFloat = 0 // F550 "make it natural": no resting ink, Hedvig as drawn once the bleed dries
    /// The softness at landing: 0.55 pt, gone at half the settle.
    static let softness: CGFloat = 0.55 // literal-ok: F507 "a bit more" bleed, stream prototype final.js
    /// The whole settle: 560 ms (twice duration.slow).
    static let duration = RNumber.motionDurationSlow * 2
    /// Eight directions the outline is thickened in, unit length.
    private static let directions: [CGSize] = (0 ..< 8).map { step in
        let angle = Double(step) * .pi / 4
        return CGSize(width: cos(angle), height: sin(angle))
    }

    /// The look at a progress through the settle (0 landing, 1 dry). Pure, so tests pin it.
    struct Look: Equatable {
        var opacity: Double
        var stroke: CGFloat
        var blur: CGFloat
    }

    static func look(at progress: CGFloat) -> Look {
        let time = min(1, max(0, progress))
        let shown = min(1, Double(time) * duration / RNumber.motionDurationInstant)
        // ink thickness settles in-out over the whole 560; the softness on curve.standard over the first 280
        let thin = UnitCurve.easeInOut.value(at: Double(time))
        let sharp = RInkPlayer.standard.value(at: min(1, Double(time) * 2))
        return Look(opacity: shown, stroke: rest + stroke * CGFloat(1 - thin), blur: softness * CGFloat(1 - sharp))
    }

    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        for line in layout {
            for run in line {
                let progress = run[RInkFresh.self] == nil ? arrival : min(arrival, fresh)
                Self.draw(run, at: progress, in: context)
            }
        }
    }

    private static func draw(_ run: Text.Layout.Run, at progress: CGFloat, in context: GraphicsContext) {
        guard progress < 1 || rest > 0 else {
            context.draw(run)
            return
        }
        let look = look(at: progress)
        var wet = context
        wet.opacity = look.opacity
        if progress < 1, look.blur > RDimension.sizeBorderHairline / 10 {
            wet.addFilter(.blur(radius: look.blur))
        }
        let reach = look.stroke / 2
        if reach > 0 {
            for direction in directions {
                var copy = wet
                copy.translateBy(x: direction.width * reach, y: direction.height * reach)
                copy.draw(run)
            }
        }
        wet.draw(run)
    }
}

/// A line landing in the thread: every word bleeds in and dries.
private struct RInkArrival: ViewModifier, Animatable {
    var progress: CGFloat

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        content.environment(\.rInkArrival, progress)
    }
}

extension EnvironmentValues {
    /// How far a landing line has dried (1 at rest); `RRetroLine` reads it into its renderer.
    @Entry var rInkArrival: CGFloat = 1
}

extension AnyTransition {
    /// F505: Retro's words land wet and dry over 560 ms. Reduce Motion: no bleed, they just appear.
    static func rInkBleed(reduceMotion: Bool) -> AnyTransition {
        guard !reduceMotion else { return .identity }
        return AnyTransition.modifier(active: RInkArrival(progress: 0), identity: RInkArrival(progress: 1))
            .animation(.linear(duration: RInkBleed.duration))
    }
}
