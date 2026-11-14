//
//  SearchProgress.swift
//  V2.you · what the page shows while an answer is being written (change 17, F110; Paper "5 · You and
//  search", frame 1): one line that says what is happening, and the place the answer will land.
//  - The line: an accent dot with a soft ring that breathes (`motion.duration.voicePulse`, the app's
//    "something is alive here" pace), then the words in SF 14, text.secondary. The words change in
//    place (Settle In Place: blur replace). Reduce Motion: the ring holds still, the words cross-fade.
//    VoiceOver reads the line when it changes.
//  - The place: the answer card's own outline, flat on the page (background.raised, radius.card, no
//    shadow), with bars where its lines will be. The answer lands on this spot and gains its shadow, so
//    the rows below move once, not twice. The bars breathe; under Reduce Motion they hold still.
//    They are surface.wash, which shows on background.raised in dark as well (surface.skeleton does not).
//
import SwiftUI

/// "found 12 · reading…" with its dot.
struct SearchStatusLine: View {
    let line: String

    @State private var out = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: RDimension.space2) {
            Circle()
                .fill(RColor.accentDefault)
                .frame(width: RDimension.space2, height: RDimension.space2)
                .background {
                    Circle()
                        .fill(RColor.accentDefault.opacity(RNumber.opacitySkeletonPulseFloor / 2))
                        .scaleEffect(reduceMotion ? Self.ring : (out ? Self.ring : 1))
                        .opacity(reduceMotion || out ? 1 : 0)
                }
                .accessibilityHidden(true)
            Text(line)
                .rText(.textMd)
                .foregroundStyle(RColor.textSecondary)
                .id(line)
                .rBlurReplace()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, RDimension.space1)
        .rAnimation(RMotion.snappy, value: line)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(RMotion.move(RNumber.motionDurationVoicePulse).repeatForever(autoreverses: true)) { out = true }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.spoken(line))
        .accessibilityAddTraits(.updatesFrequently)
        .onChange(of: line, initial: true) { _, line in
            AccessibilityNotification.Announcement(Self.spoken(line)).post()
        }
        .accessibilityIdentifier("you.search.status")
    }

    /// The ring is twice the dot: Paper's 4pt halo round an 8pt dot.
    private static let ring: CGFloat = 2 // literal-ok: a proportion of the dot, not a size

    /// "found 12, reading": no dots or ellipsis read aloud.
    static func spoken(_ line: String) -> String {
        line.replacingOccurrences(of: " · ", with: ", ").replacingOccurrences(of: "…", with: "")
    }
}

/// Where the answer will land: the card's outline with three bars.
struct AnswerSkeleton: View {
    @State private var dim = false
    @ScaledMetric(relativeTo: .title2) private var bar = RDimension.sizeSkeletonBar
    @ScaledMetric(relativeTo: .title2) private var gap = RDimension.sizeSkeletonGap
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Each bar's share of the width: two full lines and a short last one, as a paragraph ends.
    private static let widths: [CGFloat] = [1, 0.92, 0.6] // literal-ok: proportions of the card's width

    var body: some View {
        VStack(alignment: .leading, spacing: gap) {
            ForEach(Self.widths, id: \.self) { width in
                Color.clear
                    .frame(height: bar)
                    .overlay(alignment: .leading) {
                        GeometryReader { proxy in
                            RShape.rect(RDimension.radiusSmall)
                                .fill(RColor.surfaceWash)
                                .frame(width: proxy.size.width * width)
                        }
                    }
            }
        }
        .opacity(dim ? RNumber.opacitySkeletonPulseFloor : 1)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(RDimension.space5)
        .background(RColor.backgroundRaised, in: RShape.rect(RDimension.radiusCard))
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(RMotion.move(RNumber.motionDurationShimmer).repeatForever(autoreverses: true)) { dim = true }
        }
        .accessibilityHidden(true)
    }
}
