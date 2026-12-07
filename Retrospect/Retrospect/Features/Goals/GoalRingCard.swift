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
    /// G1 (N4.1): where this card comes in the page's arrival (`LockArrivalRole.piece`), so its month fills after it.
    var arrivalOrder = 0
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
            GoalWeeksGrid(weeks: ring.weeks, arrivalOrder: arrivalOrder)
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
///
/// G1 (N4.1, 7 Dec: "1. A"): as the card arrives with its page (the lock's arrival, or its replay once per opening,
/// F659), its month fills in colour only, oldest day first and ending on today, `goalFillStep` apart, starting
/// `goalFillLead` after the card. Nothing moves or scales and today's ring stays. It reads the same arrival as the
/// card, so it plays exactly when the card does: once per opening, never on a scroll or a swipe back, and a card
/// the lazy column builds later is simply full. Reduce Motion and the quick path: the month is simply full.
struct GoalWeeksGrid: View {
    let weeks: GoalWeeks
    var arrivalOrder = 0
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.lockArrival) private var arrival
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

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

    /// How a day's fill runs to `filled`: at once, on a touch's hurry, or on its own step after the card starts.
    enum FillMotion: Equatable {
        case instant
        case hurry
        case step(after: Double)

        var animation: Animation? {
            switch self {
            case .instant: nil
            case .hurry: RMotion.lockArrivalHurry
            case let .step(after): RMotion.standard(RNumber.motionDurationFast).delay(after)
            }
        }
    }

    /// The month is filled unless the card is at its arrival's start (and the arrival is staged, not a dissolve).
    /// Reduce Motion and the quick path: always full.
    static func filled(_ arrival: LockArrival, reduceMotion: Bool) -> Bool {
        !(arrival.hidden && arrival.staged) || reduceMotion || arrival.pace == .short
    }

    /// When day `index` fills: after the card starts, oldest first. A touch's hurry finishes it with everything else
    /// (the hurry also closes what is left of a fill already on its way: `GoalDaySwatch`).
    static func fillMotion(_ index: Int, arrival: LockArrival, arrivalOrder: Int, reduceMotion: Bool) -> FillMotion {
        if arrival.hidden || reduceMotion || arrival.pace == .short {
            return .instant
        }
        if arrival.hurried {
            return .hurry
        }
        let start = arrival.delay + LockArrivalRole.piece(arrivalOrder).delay + RNumber.motionDurationGoalFillLead
        return .step(after: start + RNumber.motionDurationGoalFillStep * Double(index))
    }

    /// How strongly the empty track shows under a day's shade as it fills (`shown` 0 to 1, the shade at its own
    /// `strength`): the two together are always the straight blend from the track to the filled day, so a day only
    /// ever darkens toward its colour, never dips lighter mid-way, and rests exactly as the still grid draws it.
    static func trackOpacity(shown: Double, strength: Double) -> Double {
        let fill = min(max(shown, 0), 1)
        guard fill < 1 else { return 0 }
        return (1 - fill) / (1 - min(max(strength, 0), 1) * fill)
    }

    private func day(_ index: Int, cooled: Bool) -> some View {
        let shade = fill(weeks.days[index], cooled: cooled)
        let filled = Self.filled(arrival, reduceMotion: reduceMotion)
        // an active day starts as the empty track and takes its colour; colour only, nothing moves
        return GoalDaySwatch(
            progress: !weeks.days[index].isActive || filled ? 1 : 0,
            hurry: arrival.hurried ? 1 : 0,
            shade: shade.colour,
            strength: shade.strength
        )
        // nearest the day, so a touch mid-arrival finishes every day's fill with the rest of the arrival
        .animation(arrival.hidden ? nil : RMotion.lockArrivalHurry, value: arrival.hurried)
        .animation(Self.fillMotion(index, arrival: arrival, arrivalOrder: arrivalOrder, reduceMotion: reduceMotion).animation, value: filled)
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

    /// A day's colour, and the strength it is drawn at (the track and a blank day are opaque in their own way).
    private func fill(_ day: GoalWeeks.Day, cooled: Bool) -> (colour: Color, strength: Double) {
        guard case let .level(level) = day else { return (.clear, 1) }
        guard let strength = Self.strength(level: level, increasedContrast: contrast == .increased) else {
            return (RColor.surfaceTrack, 1)
        }
        return ((cooled ? RColor.textSecondary : RColor.goalDid).opacity(strength), strength)
    }
}

/// One day of the month as it fills (G1): its shade over the empty track, both from one animatable progress and a
/// touch's hurry beside it, as the lock's parts are (`LockArrivalEffect`), so a hurry closes what is left of a day's
/// own delayed fill from wherever it is. The look is a pure function of the two.
private struct GoalDaySwatch: View, Animatable {
    var progress: Double
    var hurry: Double
    let shade: Color
    let strength: Double

    var animatableData: AnimatablePair<Double, Double> {
        get { AnimatablePair(progress, hurry) }
        set {
            progress = newValue.first
            hurry = newValue.second
        }
    }

    var body: some View {
        let shown = LockArrivalLook.hurried(progress, by: hurry)
        ZStack {
            RShape.rect(RDimension.radiusSmall).fill(RColor.surfaceTrack)
                .opacity(GoalWeeksGrid.trackOpacity(shown: shown, strength: strength))
            RShape.rect(RDimension.radiusSmall).fill(shade).opacity(shown)
        }
    }
}
