//
//  GoalRingCard.swift
//  G.goal-rings (change 16), redrawn for pace (F512, F517, F518, F536: the founder's pick "U1, 6 pt gap"): the goal
//  as one card. The goal in the display serif, where you are in one line under it, then the last four weeks as a
//  calendar the width of the card: Monday to Sunday, one day each, shaded by how often the goal came up, today
//  ringed. One gap between the days across and down (size.goal.dayGap: "I want the grid to feel a lot more
//  uniform"). Raised paper, radius.card. Tapping the card opens it in place to the read's other lines, and tapping
//  again folds it back. A guessed title or status says "Retro thinks", as the open lines do.
//  The demo's goals tab (GL-1) uses this card too, opening GL-2 (`opens`) instead of in place.
//
import SwiftUI

extension RTextStyle {
    /// The goal on a card (board 4C: Hedvig Letters Serif, about 19; the scale's 18).
    static let goalRingTitle = RTextStyle(
        family: .display,
        size: RDimension.fontSizeLg,
        weight: .regular,
        tracking: RNumber.fontTrackingCard,
        leading: 1.2,
        relativeTo: .headline
    )

    /// The open card's lines (board 4C: SF 12).
    static let goalRingLine = RTextStyle(
        family: .text,
        size: RDimension.fontSizeSm,
        weight: .regular,
        tracking: RNumber.fontTrackingNone,
        leading: 1.3,
        relativeTo: .footnote
    )

    /// The day letters over the four weeks: Geist 11, medium, tracking-label.
    static let goalDayLetter = RTextStyle(
        family: .label,
        size: RDimension.fontSizeXs,
        weight: .medium,
        tracking: RNumber.fontTrackingLabel,
        leading: 1,
        relativeTo: .caption2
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
                // the sheet spring: the card grows to its size and stops, it never overshoots and shrinks back
                withAnimation(reduceMotion ? RMotion.standard(RNumber.motionDurationFast) : RMotion.sheet) { open.toggle() }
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
                withAnimation(RMotion.sheet) { open.toggle() }
            }
        }
        #endif
    }

    /// Capped text needs a tap that can reveal the rest; partial reads have nothing to expand.
    static func lineLimits(for ring: GoalRing, open: Bool, typeSize: DynamicTypeSize) -> (title: Int?, status: Int?) {
        if open || ring.details.isEmpty || typeSize.isAccessibilitySize {
            return (nil, nil)
        }
        return (2, 2)
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: RDimension.space4) {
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
                if let status = ring.statusLine {
                    Text(status)
                        .rText(.textMd)
                        .foregroundStyle(RColor.textSecondary)
                        .lineLimit(Self.lineLimits(for: ring, open: open, typeSize: typeSize).status)
                }
            }
            GoalWeeksGrid(weeks: ring.weeks)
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
        // the card's depth is drawn behind its content, so only the card casts a shadow: the days stay flat on it
        .background { Color.clear.rRaised() }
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

/// The four weeks (F536, U1): seven columns the width of the card, the day letters over them, one gap
/// (size.goal.dayGap) across and down. A day is the track when nothing happened, else the goal's colour at three
/// strengths (opacity.goalDayLight, opacity.goalDayMid, full). The colour is goal.did; this week's row alone turns
/// text.secondary once the week cools, so the weeks before keep their record. Today is ringed in ink; days after
/// today, and days before the goal was named, keep their place and draw nothing.
struct GoalWeeksGrid: View {
    let weeks: GoalWeeks
    @Environment(\.colorSchemeContrast) private var contrast

    static let letters = ["M", "T", "W", "T", "F", "S", "S"]
    /// How far today's ring stands off its day: the ring's gap, then the ring's own line.
    static let todayRingInset = RDimension.sizeBorderRing + RDimension.sizeBorderDefault
    /// Today's ring is concentric with its day: the day's corner plus how far out the ring's outer edge sits.
    static let todayRingRadius = RDimension.radiusSmall + todayRingInset

    var body: some View {
        Grid(horizontalSpacing: RDimension.sizeGoalDayGap, verticalSpacing: RDimension.sizeGoalDayGap) {
            GridRow {
                ForEach(Self.letters.indices, id: \.self) { column in
                    Text(Self.letters[column])
                        .rText(.goalDayLetter)
                        .foregroundStyle(column == weeks.today % 7 ? RColor.textPrimary : RColor.textLabel)
                        .frame(maxWidth: .infinity)
                }
            }
            // the pace is worked out once for the grid, not once a day
            let cooled = weeks.cooled
            ForEach(0 ..< GoalWeeks.weekCount, id: \.self) { row in
                GridRow {
                    ForEach(0 ..< 7, id: \.self) { column in
                        day(row * 7 + column, cooled: cooled.contains(row * 7 + column))
                    }
                }
            }
        }
        .accessibilityHidden(true)
    }

    /// How strongly a day is filled with its colour; nil is the empty track. With Increase Contrast on, the shades
    /// step up one so a once-day stands off the track.
    static func strength(level: Int, increasedContrast: Bool) -> Double? {
        switch level {
        case ..<1: nil
        case 1: increasedContrast ? RNumber.opacityGoalDayMid : RNumber.opacityGoalDayLight
        case 2: increasedContrast ? 1 : RNumber.opacityGoalDayMid
        default: 1
        }
    }

    private func day(_ index: Int, cooled: Bool) -> some View {
        RShape.rect(RDimension.radiusSmall)
            .fill(fill(weeks.days[index], cooled: cooled))
            .aspectRatio(1, contentMode: .fit)
            .frame(maxWidth: .infinity)
            .overlay {
                if index == weeks.today {
                    // today: a thin ink ring standing just off the day, inside the gap
                    RShape.rect(Self.todayRingRadius)
                        .strokeBorder(RColor.textPrimary, lineWidth: RDimension.sizeBorderDefault)
                        .padding(-Self.todayRingInset)
                }
            }
    }

    private func fill(_ day: GoalWeeks.Day, cooled: Bool) -> Color {
        guard case let .level(level) = day else { return .clear }
        guard let strength = Self.strength(level: level, increasedContrast: contrast == .increased) else {
            return RColor.surfaceTrack
        }
        return (cooled ? RColor.textSecondary : RColor.goalDid).opacity(strength)
    }
}
