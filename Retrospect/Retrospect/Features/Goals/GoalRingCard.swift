//
//  GoalRingCard.swift
//  G.goal-rings (change 16; Paper "4 · Goal cards" option C, node 3SX7-0): the goal as one compact card. The ring
//  on the left (size.goal.cardRing, stroke size.goal.cardRingStroke; goal.did on surface.track), the goal in the display
//  serif, and "next: …" under it in text.secondary. Raised paper, radius.card. Tapping the card opens it in place
//  to the read's other lines (where you are, what you want), and tapping again folds it back; the ring stays put.
//  A guessed title or next step says "Retro thinks", as the open lines do.
//  G.polish (change 13): the demo's goals tab (GL-1) uses this card too, opening GL-2 (`opens`) instead of in place;
//  board 4C's measures, on the live tab's card as well: ring 52 / stroke 5 (size.goal.cardRing,
//  size.goal.cardRingStroke; size.goal.ring and ringStroke stay, frozen, with no users), 20 at the sides, 16 top and
//  bottom. A goal it's too early to tell for draws the track alone, no arc.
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
        .accessibilityLabel(ring.spoken(open: open))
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

    /// Capped text needs a tap that can reveal the rest; partial reads have nothing to expand.
    static func lineLimits(for ring: GoalRing, open: Bool, typeSize: DynamicTypeSize) -> (title: Int?, next: Int?) {
        if open || ring.details.isEmpty || typeSize.isAccessibilitySize {
            return (nil, nil)
        }
        return (3, 2)
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: RDimension.space4) {
            HStack(alignment: .center, spacing: RDimension.space3) {
                GoalProgressRing(progress: ring.isEarly ? 0 : ring.progress)
                VStack(alignment: .leading, spacing: RDimension.space1) {
                    if ring.titleIsGuess {
                        Text(GoalReadWords.guess)
                            .rText(.label)
                            .foregroundStyle(RColor.textLabel)
                    }
                    Text(ring.title)
                        .rText(.goalRingTitle)
                        .foregroundStyle(RColor.textPrimary)
                        .lineLimit(Self.lineLimits(for: ring, open: open, typeSize: typeSize).title)
                    if let next = ring.nextLine {
                        Text(next)
                            .rText(.goalRingLine)
                            .foregroundStyle(RColor.textSecondary)
                            .lineLimit(Self.lineLimits(for: ring, open: open, typeSize: typeSize).next)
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
            Text(line.heading)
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
}

/// The ring: the track all the way round, the guess (none at 0) drawn from twelve o'clock, clockwise, with round ends.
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
                // too early to tell (progress 0): the track alone; a round-capped zero-length arc would print a dot
                .opacity(progress > 0 ? 1 : 0)
        }
        .frame(width: RDimension.sizeGoalCardRing, height: RDimension.sizeGoalCardRing)
        .accessibilityHidden(true)
    }
}
