//
//  DreamingDot.swift
//  Change 48 (dreaming E1, F238 F243): the blue dot that breathes while Retro reads, with a small quill in our
//  ink style writing inside it. Ported as it is from the picked prototype (proto/onboarding-v2-14nov 15b514a3,
//  ProtoOnbDreamE2.swift `dot`): the same gradient, rim and halo, the same quill on the 24 pt grid, the same
//  breath, nib tick and ink line, except that the breath never goes below the dot's own size (F208, no scale-down).
//  Reduce Motion: the dot and the quill rest (no repeating motion).
//  F369: how the quill moves is `FeatherMotion`. Option 0 (`tick`) is everything above, untouched; options 1 to 3
//  draw the same quill and line from a pose for the moment, on the display's own clock.
//  F374: the quill is the ink set's feather (`RGlyph.feather` through `RIcon`), never scaled; only the dot breathes.
//
import SwiftUI

struct DreamingDot: View {
    /// F369: which feather motion plays (the pick, or a DEBUG launch argument).
    var motion: FeatherMotion = .current

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// When the dot appeared: the posed motions count from here.
    @State private var appeared = Date()
    @State private var breathe = false
    @State private var writing = false
    @State private var stroke: CGFloat = 0

    /// The prototype's numbers, kept as they are (E1 was picked as it moves).
    private enum Look {
        static let inkOpacity = 0.85 // literal-ok: the written line's ink, as the prototype
        static let nibAnchor = UnitPoint(x: 0.17, y: 0.83) // literal-ok: the nib's place on the 24pt grid
        static let nibTurnWriting = -7.0 // literal-ok: degrees, the nib's tick
        static let nibTurnResting = 4.0 // literal-ok: degrees, the nib's tick
        /// The breath's top, as the prototype. Its bottom is the dot's own size, never smaller: the prototype breathed
        /// down to 0.96, and nothing moves back on the Z axis (F208), so the breath only ever swells from rest.
        static let breathIn: CGFloat = 1.05 // literal-ok: the prototype's breath
        static let breathOut: CGFloat = 1
        /// F369, options 1 to 3: the quill sits so its nib rests on the start of the line, and the line is the
        /// nib's travel long.
        static let posedQuill = CGSize(width: -4, height: 2) // literal-ok: the options' own place in the 64pt dot
        static let posedLine = CGSize(width: -7, height: RDimension.space3) // literal-ok: whole points, so the line is crisp
        static let posedLineLength: CGFloat = 10 // literal-ok: the nib's travel (FeatherMotion)
    }

    var body: some View {
        ZStack {
            Circle()
                .fill(LinearGradient(colors: [RColor.glowPrimaryGradientTop, RColor.glowPrimaryGradientBottom], startPoint: .top, endPoint: .bottom))
                .overlay { Circle().strokeBorder(RColor.glowPrimaryRim, lineWidth: RDimension.sizeBorderDefault) }
                .shadow(color: RColor.glowPrimaryHalo, radius: RDimension.space4 + RDimension.sizeBorderRing)
                // F374: only the dot breathes. The feather is never scaled, so its edges stay on the pixel grid
                .scaleEffect(breathe ? Look.breathIn : Look.breathOut)
                .animation(reduceMotion ? nil : RMotion.dreamBreath, value: breathe)
            if motion == .tick {
                tickingQuill
            } else {
                TimelineView(.animation(paused: reduceMotion)) { context in
                    posedQuill(reduceMotion ? .rest : motion.pose(at: context.date.timeIntervalSince(appeared)))
                }
            }
        }
        .frame(width: RDimension.space16, height: RDimension.space16)
        .onAppear {
            guard !reduceMotion else {
                stroke = 1
                return
            }
            breathe = true
            guard motion == .tick else { return }
            writing = true
            withAnimation(RMotion.quillStroke) { stroke = 1 }
        }
        .accessibilityHidden(true)
    }

    /// F374 (founder: "make sure the feather icon has like the inky feel"): the feather is the ink set's own drawing
    /// (`RGlyph.feather`, in the ink pack with the other 51), drawn by `RIcon` like every ink icon: the same outline
    /// and joins, the stroke-by-size and Bold Text rules, and it inks itself in when the dot appears. The motion only
    /// moves and turns the whole glyph about its nib; it never scales or fades it.
    private var feather: some View {
        RIcon(.feather, size: RDimension.space6, tint: RColor.glowPrimaryForeground, arrives: true)
    }

    /// Option 0, as the prototype: the nib's tick and the ink line on their own repeating animations.
    @ViewBuilder private var tickingQuill: some View {
        // the line it writes: drawn out under the nib, then lifts away
        RShape.pill
            .fill(RColor.glowPrimaryForeground.opacity(Look.inkOpacity))
            .frame(width: RDimension.space4 * stroke, height: RDimension.sizeBorderRing)
            .frame(width: RDimension.space4, alignment: .leading)
            .offset(x: -RDimension.space1, y: RDimension.space3 + RDimension.sizeBorderDefault)
        feather
            // the nib ticks as it writes: a small turn about the nib, with a step along the line
            .rotationEffect(.degrees(writing ? Look.nibTurnWriting : Look.nibTurnResting), anchor: Look.nibAnchor)
            .offset(x: writing ? RDimension.space1 : -RDimension.space1 / 2)
            .animation(reduceMotion ? nil : RMotion.quillNib, value: writing)
    }

    /// Options 1 to 3: the quill and its line where the pose puts them (one on top of the other: a timeline's
    /// content is not a layer stack by itself).
    private func posedQuill(_ pose: FeatherPose) -> some View {
        ZStack {
            RShape.pill
                // F374: full ink (the line only fades as the nib lifts away), nothing washed
                .fill(RColor.glowPrimaryForeground.opacity(pose.inkOpacity))
                .frame(width: Look.posedLineLength * pose.ink, height: RDimension.sizeBorderRing)
                .frame(width: Look.posedLineLength, alignment: motion.inkFromCentre ? .center : .leading)
                .offset(Look.posedLine)
            feather
                .rotationEffect(.degrees(pose.turn), anchor: motion.inkFromCentre ? .center : Look.nibAnchor)
                // no fade on the feather: it arrives as ink does, written in by the ink renderer (`arrives`)
                .offset(x: Look.posedQuill.width + pose.x, y: Look.posedQuill.height + pose.y)
        }
    }
}

#if DEBUG
#Preview("dreaming dot · F369 options 0 to 3") {
    HStack(spacing: RDimension.space4) {
        ForEach(FeatherMotion.allCases, id: \.rawValue) { DreamingDot(motion: $0) }
    }
    .padding(RDimension.space8)
    .background(RColor.backgroundCanvas)
}
#endif
