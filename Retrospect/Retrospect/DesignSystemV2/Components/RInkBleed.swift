//
//  RInkBleed.swift
//  F505 / F507 (founder's pick, B "bleed, then sharpen" in Hedvig, "a bit more"): Retro's new words land a little
//  over-inked and dry to the reading weight. Hedvig has no weight axis, so the thickness is the same letters drawn
//  a hair outward (an outline stroke that changes no width, so nothing reflows): 0.75 pt settling to 0 over 560 ms,
//  with a 0.55 pt softness gone in the first 280 ms; the words show over the first 80 ms. Only the new words bleed;
//  words already dry stay still, and dry ink is Hedvig as drawn (F550). A reply of several lines dries line by line,
//  each one `motion.stagger` after the one above. Reduce Motion: no bleed, the words just appear.
//
import SwiftUI

/// Marks words that have just arrived, with the moment they did (`RInkBleed` dries each against its own start, so
/// words streamed in quick succession each get their whole settle).
struct RInkFresh: TextAttribute, Equatable {
    var start: TimeInterval
}

/// Draws a text with its new words wet. `arrival` is the whole text landing (0 to 1 across `window`); `now` is the
/// clock the words marked `RInkFresh` dry against.
struct RInkBleed: TextRenderer {
    var arrival: CGFloat = 1
    var now: TimeInterval = 0

    /// The stroke at landing ("a bit more"): 0.75 pt, half each side of the outline.
    static let stroke: CGFloat = 0.75 // literal-ok: F507 "a bit more" bleed, stream prototype final.js
    /// The softness at landing: 0.55 pt, gone at half the settle.
    static let softness: CGFloat = 0.55 // literal-ok: F507 "a bit more" bleed, stream prototype final.js
    /// One line's settle: 560 ms (twice duration.slow).
    static let duration = RNumber.motionDurationSlow * 2
    /// The longest a text is wet: the last staggered line's settle.
    static let window = duration + RNumber.motionStaggerMax * RNumber.motionStagger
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
        let thin = RMotion.inkSettle.value(at: Double(time))
        let sharp = RInkPlayer.standard.value(at: min(1, Double(time) * 2))
        return Look(opacity: shown, stroke: stroke * CGFloat(1 - thin), blur: softness * CGFloat(1 - sharp))
    }

    /// How far a line has dried, `elapsed` seconds after its words arrived: each line starts `motion.stagger` after
    /// the one above (held at `motion.staggerMax` lines), then takes the whole settle. Pure, so tests pin it.
    static func progress(elapsed: TimeInterval, line: Int) -> CGFloat {
        guard elapsed < window else { return 1 }
        let delay = min(Double(max(0, line)), RNumber.motionStaggerMax) * RNumber.motionStagger
        return CGFloat(min(1, max(0, (elapsed - delay) / duration)))
    }

    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        // the first line each batch of fresh words shows on: its stagger counts from there
        var firstLine: [TimeInterval: Int] = [:]
        for (index, line) in layout.enumerated() {
            let landing = Self.progress(elapsed: Double(arrival) * Self.window, line: index)
            var runs: [Text.Layout.Run] = []
            var shared: CGFloat = 1
            for run in line {
                var progress = landing
                if let fresh = run[RInkFresh.self] {
                    let first = firstLine[fresh.start] ?? index
                    firstLine[fresh.start] = first
                    progress = min(landing, Self.progress(elapsed: now - fresh.start, line: index - first))
                }
                if progress != shared, !runs.isEmpty {
                    Self.draw(runs, at: shared, in: context)
                    runs.removeAll(keepingCapacity: true)
                }
                shared = progress
                runs.append(run)
            }
            Self.draw(runs, at: shared, in: context)
        }
    }

    /// One line's runs at one progress, as a single layer: the show and the softness apply once to the whole, never
    /// to overlapping copies (ten stacked draws were full strength on the first frame), and the outline copies fade
    /// with the stroke, so the last wet frame is the dry text and nothing steps when the plain draw takes over.
    private static func draw(_ runs: [Text.Layout.Run], at progress: CGFloat, in context: GraphicsContext) {
        guard !runs.isEmpty else { return }
        guard progress < 1 else {
            for run in runs {
                context.draw(run)
            }
            return
        }
        let look = look(at: progress)
        guard look.opacity > 0 else { return }
        var wet = context
        wet.opacity = look.opacity
        if look.blur > RDimension.sizeBorderHairline / 10 {
            wet.addFilter(.blur(radius: look.blur))
        }
        let reach = look.stroke / 2
        wet.drawLayer { layer in
            if reach > 0 {
                var outline = layer
                outline.opacity = Double(look.stroke / stroke)
                for direction in directions {
                    var copy = outline
                    copy.translateBy(x: direction.width * reach, y: direction.height * reach)
                    for run in runs {
                        copy.draw(run)
                    }
                }
            }
            for run in runs {
                layer.draw(run)
            }
        }
    }
}

/// What is dry and what is still wet in a line of Retro's words, as its text changes in place. Pure, so tests pin it.
struct RInkLedger: Equatable {
    /// A stretch of the text: dry (`start` nil), or wet since `start`.
    struct Piece: Equatable {
        var text: String
        var start: TimeInterval?
    }

    private(set) var text: String
    private(set) var pieces: [Piece]

    /// A text already on the page: all dry.
    init(_ text: String) {
        self.text = text
        pieces = [Piece(text: text, start: nil)]
    }

    /// The text became `new` at `now`: words added to the end are wet from now and what was there keeps its own
    /// clock (words still drying carry on, they never snap dry); any other change is a new text, all wet.
    mutating func take(_ new: String, at now: TimeInterval) {
        guard new != text else { return }
        if new.hasPrefix(text) {
            pieces.append(Piece(text: String(new.dropFirst(text.count)), start: now))
        } else {
            pieces = [Piece(text: new, start: now)]
        }
        text = new
    }

    /// The ledger as it will be once it has taken `new`: what the page draws in the pass before the change is noted,
    /// so new words are never drawn dry for a frame.
    func taking(_ new: String, at now: TimeInterval) -> RInkLedger {
        var next = self
        next.take(new, at: now)
        return next
    }

    /// When the last wet words are dry; nil when everything is.
    var driesAt: TimeInterval? {
        pieces.compactMap(\.start).max().map { $0 + RInkBleed.window }
    }

    /// Folds everything that has dried by `now` back into plain text.
    mutating func settle(at now: TimeInterval) {
        var settled: [Piece] = []
        for piece in pieces {
            let dry = piece.start.map { $0 + RInkBleed.window <= now } ?? true
            if dry, let last = settled.last, last.start == nil {
                settled[settled.count - 1].text = last.text + piece.text
            } else {
                settled.append(Piece(text: piece.text, start: dry ? nil : piece.start))
            }
        }
        pieces = settled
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
    /// F505: Retro's words land wet and dry, line by line, over `RInkBleed.window`. Reduce Motion: no bleed, they
    /// just appear.
    static func rInkBleed(reduceMotion: Bool) -> AnyTransition {
        guard !reduceMotion else { return .identity }
        return AnyTransition.modifier(active: RInkArrival(progress: 0), identity: RInkArrival(progress: 1))
            .animation(RMotion.clock(RInkBleed.window))
    }
}
