//
//  GoalRingCard.swift
//  G.goal-rings (change 16; Paper "4 · Goal cards" option C, node 3SX7-0): the goal as one compact card. The ring
//  on the left (size.goal.cardRing, stroke size.goal.cardRingStroke; goal.did on surface.track), the goal in the display
//  serif, and "next: …" under it in text.secondary. Raised paper, radius.card. Tapping the card opens it in place
//  to the read's other lines (where you are, what you want), and tapping again folds it back; the ring stays put.
//  G.polish (change 13): the demo's goals tab (GL-1) uses this card too, opening GL-2 (`open`) instead of in place;
//  board 4C's measures: ring 52 / stroke 5 (size.goal.cardRing, size.goal.cardRingStroke; size.goal.ring stays 44,
//  frozen), 20 at the sides, 16 top and bottom.
//
import SwiftUI

extension RTextStyle {
    /// The goal on a ring card (board 4C: Hedvig Letters Serif, about 19; the scale's 18).
    static let goalRingTitle = RTextStyle(
        family: .display,
        size: RDimension.fontSizeLg,
        weight: .regular,
        tracking: RNumber.fontTrackingCard,
        leading: 1.2,
        relativeTo: .headline
    )

    /// "next: …" and the open card's lines (board 4C: SF 12).
    static let goalRingLine = RTextStyle(
        family: .text,
        size: RDimension.fontSizeSm,
        weight: .regular,
        tracking: RNumber.fontTrackingNone,
        leading: 1.3,
        relativeTo: .footnote
    )
}

struct GoalRingCard: View {
    let ring: GoalRing
    /// Opens the goal somewhere else (GL-2 on the demo's stack); nil opens the card in place.
    var opens: (() -> Void)?
    @State private var open = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Button {
            if let opens {
                opens()
            } else {
                withAnimation(reduceMotion ? RMotion.standard(RNumber.motionDurationFast) : RMotion.settle) { open.toggle() }
            }
        } label: {
            card
        }
        .rPress()
        .disabled(opens == nil && ring.details.isEmpty)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(spoken)
        .accessibilityHint(hint)
        .accessibilityIdentifier("goals.ring")
        #if DEBUG
        // film strips (`-GoalRingAutoplay`): open, hold, fold, the same way every take
        .task {
            guard ProcessInfo.processInfo.arguments.contains("-GoalRingAutoplay") else { return }
            for _ in 0 ..< 2 {
                do { try await Task.sleep(for: .seconds(1.5)) } catch { return }
                withAnimation(RMotion.settle) { open.toggle() }
            }
        }
        #endif
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: RDimension.space4) {
            HStack(alignment: .center, spacing: RDimension.space3) {
                GoalProgressRing(progress: ring.progress)
                VStack(alignment: .leading, spacing: RDimension.space1) {
                    Text(ring.title)
                        .rText(.goalRingTitle)
                        .foregroundStyle(RColor.textPrimary)
                        .lineLimit(open || typeSize.isAccessibilitySize ? nil : 3)
                    if let next = ring.next {
                        Text(GoalReadWords.next(next))
                            .rText(.goalRingLine)
                            .foregroundStyle(RColor.textSecondary)
                            .lineLimit(open || typeSize.isAccessibilitySize ? nil : 2)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            if open {
                VStack(alignment: .leading, spacing: RDimension.space3) {
                    ForEach(ring.details.indices, id: \.self) { index in
                        detail(ring.details[index])
                    }
                }
                .transition(.rBlurReplace(reduceMotion: reduceMotion))
            }
        }
        .multilineTextAlignment(.leading)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, RDimension.space4)
        .padding(.horizontal, RDimension.space5)
        .frame(maxWidth: .infinity, alignment: .leading)
        // the opening lines stay inside the card while it grows and shrinks: nothing prints over the page below
        .clipShape(RShape.rect(RDimension.radiusCard))
        .rRaised()
        .contentShape(RShape.rect(RDimension.radiusCard))
    }

    private func detail(_ line: GoalRing.Detail) -> some View {
        VStack(alignment: .leading, spacing: RDimension.space1) {
            Text(line.isGuess ? "\(line.label) · \(GoalReadWords.guess.lowercased())" : line.label)
                .rText(.label)
                .foregroundStyle(RColor.textLabel)
            Text(line.text)
                .rText(.textMd)
                .foregroundStyle(RColor.textSecondary)
        }
    }

    private var hint: String {
        if opens != nil {
            return "opens the goal"
        }
        return ring.details.isEmpty ? "" : (open ? "folds the card" : "opens the card")
    }

    private var spoken: String {
        var parts = [ring.title, ring.spokenProgress]
        if let next = ring.next {
            parts.append(GoalReadWords.next(next))
        }
        if open {
            parts += ring.details.map { "\($0.label): \($0.text)" }
        }
        return parts.joined(separator: ". ")
    }
}

/// The ring: the track all the way round, the guess drawn from twelve o'clock, clockwise, with round ends.
struct GoalProgressRing: View {
    let progress: Double

    var body: some View {
        ZStack {
            Circle()
                .strokeBorder(RColor.surfaceTrack, lineWidth: RDimension.sizeGoalCardRingStroke)
            Circle()
                .inset(by: RDimension.sizeGoalCardRingStroke / 2)
                .trim(from: 0, to: progress)
                .stroke(RColor.goalDid, style: StrokeStyle(lineWidth: RDimension.sizeGoalCardRingStroke, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .frame(width: RDimension.sizeGoalCardRing, height: RDimension.sizeGoalCardRing)
        .accessibilityHidden(true)
    }
}
