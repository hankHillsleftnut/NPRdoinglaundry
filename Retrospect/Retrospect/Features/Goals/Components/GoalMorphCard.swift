//
//  GoalMorphCard.swift
//  Goals B, "slide then rise": the goal card at rest, and the face it shares with the lifted card. The card is the
//  short name on one line, the count line under it ("3 days so far this week · 6 last week": a number you read, not
//  a shade you decode), then the four weeks as built (U1, F536: full width, letters, one 6 pt gap, today ringed).
//  The face draws one shape per day, the same shape from the card to the page and back: it is never faded and never
//  swapped for a second object (NOTES §3 row 1). The resting card and the lifted card at k 1 are the same drawing,
//  so the lift starts from exactly what was on screen.
//
import SwiftUI

/// The name, the count line, the weekday letters and the days, for any moment of the morph. Drawn in the lifted
/// card's own space (top left), so the resting card draws it with k 1 and nothing on its way.
struct GoalMorphFace: View {
    let title: String
    let weeks: GoalWeeks
    let layout: GoalMorphLayout
    /// 1 the card, 0 the page.
    var k: Double = 1
    /// The way home (1 on the way out).
    var m: Double = 1
    /// Seconds since the tap; 0 is the card at rest.
    var openElapsed: Double = 0
    /// The words' height as laid out, for the card to size itself by.
    var measured: ((CGFloat) -> Void)?

    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let origin = layout.origin(k: k)
        ZStack(alignment: .topLeading) {
            head
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { measured?($0) }
                .frame(width: layout.innerWidth, alignment: .leading)
                .offset(x: origin.x, y: origin.y)
            Group {
                letters
                days
                todayRing
            }
            // the days are read once, as counts, by whoever holds the face: never as 25 shapes
            .accessibilityHidden(true)
        }
    }

    private var head: some View {
        VStack(alignment: .leading, spacing: GoalMorphSpec.headInside) {
            Text(title)
                .rText(.goalRingTitle)
                .foregroundStyle(RColor.textPrimary)
                .lineLimit(1)
            Text(weeks.countLine)
                .rText(.textMd)
                .foregroundStyle(RColor.textSecondary)
                .lineLimit(1)
        }
    }

    /// The weekday letters go in 120 ms from the tap, and come back over the last 0.3 of the way home.
    private var lettersShown: Double {
        let out = GoalMorphMath.clamp(openElapsed / GoalMorphSpec.lettersOut)
        let back = GoalMorphMath.clamp(m / GoalMorphSpec.lettersBack)
        return 1 - min(out, back)
    }

    @ViewBuilder private var letters: some View {
        let shown = lettersShown
        if shown > 0 {
            ForEach(GoalWeeksGrid.letters.indices, id: \.self) { column in
                let place = layout.letter(column, k: k)
                Text(GoalWeeksGrid.letters[column])
                    .rText(.goalDayLetter)
                    .foregroundStyle(column == weeks.today % GoalWeeksGrid.letters.count ? RColor.textPrimary : RColor.textLabel)
                    .lineLimit(1)
                    .fixedSize()
                    .frame(width: place.width, height: place.height)
                    .offset(x: place.minX, y: place.minY)
                    .opacity(shown)
            }
        }
    }

    private func tile(_ index: Int, level: Int) -> GoalMorphLayout.Tile {
        layout.tile(index, level: level, k: k, day: GoalMorphMath.day(index, openElapsed: openElapsed, m: m))
    }

    private var days: some View {
        // the pace is worked out once for the face, not once a day
        let cooled = weeks.cooled
        return ForEach(0 ..< GoalWeeks.length, id: \.self) { index in
            if let level = weeks.level(index) {
                let place = tile(index, level: level)
                RShape.rect(place.radius)
                    .fill(colour(level, cooled: cooled.contains(index)))
                    .frame(width: place.rect.width, height: place.rect.height)
                    .offset(x: place.rect.minX, y: place.rect.minY)
            }
        }
    }

    /// Today's ring rides on its day: around the square at rest, around the bar on the page. An empty today keeps
    /// a ring a bar's least height tall, so the stub is not lost in it.
    @ViewBuilder private var todayRing: some View {
        if let level = weeks.level(weeks.today) {
            let day = GoalMorphMath.day(weeks.today, openElapsed: openElapsed, m: m)
            let tile = layout.tile(weeks.today, level: level, k: k, day: day)
            let inset = GoalWeeksGrid.todayRingInset
            let cell = GoalMorphLayout.cell(in: layout.column(k: k))
            let least = level > 0 ? 0 : GoalMorphMath.lerp(cell, GoalMorphSpec.barMin, day.narrow)
            let ring = CGRect(
                x: tile.rect.minX,
                y: tile.rect.maxY - max(tile.rect.height, least),
                width: tile.rect.width,
                height: max(tile.rect.height, least)
            ).insetBy(dx: -inset, dy: -inset)
            RShape.rect(min(tile.radius + inset, ring.width / 2))
                .strokeBorder(RColor.textPrimary, lineWidth: RDimension.sizeBorderDefault)
                .frame(width: ring.width, height: ring.height)
                .offset(x: ring.minX, y: ring.minY)
        }
    }

    /// A day's colour: the track when nothing happened, else the goal's colour at three strengths; this week's row
    /// alone cools (as `GoalWeeksGrid`).
    private func colour(_ level: Int, cooled: Bool) -> Color {
        guard let strength = GoalWeeksGrid.strength(level: level, increasedContrast: contrast == .increased) else {
            return RColor.surfaceTrack
        }
        return (cooled ? RColor.textSecondary : RColor.goalDid).opacity(strength)
    }
}

extension GoalMorphLayout {
    /// The top of the highest day at this moment: Retro's line only shows where no day is (NOTES §3 row 5).
    func daysTop(_ weeks: GoalWeeks, k: Double, openElapsed: Double, m: Double) -> CGFloat {
        var top = CGFloat.greatestFiniteMagnitude
        for index in 0 ..< GoalWeeks.length {
            guard let level = weeks.level(index) else { continue }
            let day = GoalMorphMath.day(index, openElapsed: openElapsed, m: m)
            top = min(top, tile(index, level: level, k: k, day: day).rect.minY)
        }
        return top
    }

    /// The resting card's height for a width and its words' height.
    static func cardHeight(width: CGFloat, headHeight: CGFloat) -> CGFloat {
        GoalMorphLayout(cardWidth: width, page: .zero, pageTop: 0, headHeight: headHeight, trendHeight: 0).cardHeight
    }
}

/// The card is as wide as it is offered and as tall as its words and four weeks need at that width.
private struct GoalMorphCardSize: SwiftUI.Layout {
    var headHeight: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews _: Subviews, cache _: inout ()) -> CGSize {
        let width = proposal.replacingUnspecifiedDimensions().width
        return CGSize(width: width, height: max(GoalMorphLayout.cardHeight(width: width, headHeight: headHeight), 0))
    }

    func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache _: inout ()) {
        for subview in subviews {
            subview.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
        }
    }
}

struct GoalMorphCard: View {
    let goal: GoalSummary
    private let weeks: GoalWeeks
    /// The card is up as the page: its place shows the empty slot it will come home to.
    var lifted = false
    /// Lifts the goal with what the card measured; nil for a goal with no page, which is a plain card.
    var open: ((GoalMorphModel.Opened) -> Void)?
    /// The card's place on the screen changed.
    var moved: ((CGRect) -> Void)?

    /// The two lines at the default size, until the card has measured them (ours: 21.6 + 4 + 19).
    private static let headEstimate: CGFloat = 45 // literal-ok: goalRingTitle's line, the inside gap, textMd's line
    @State private var headHeight = GoalMorphCard.headEstimate
    /// What the card knows about itself that draws nothing: read at the tap.
    @State private var measures = Measures()

    private final class Measures {
        var frame = CGRect.zero
        var trendHeight: CGFloat = 0
    }

    init(goal: GoalSummary, lifted: Bool = false, open: ((GoalMorphModel.Opened) -> Void)? = nil, moved: ((CGRect) -> Void)? = nil) {
        self.goal = goal
        weeks = GoalRing(goal).weeks
        self.lifted = lifted
        self.open = open
        self.moved = moved
    }

    var body: some View {
        if open != nil {
            Button(action: lift) { card }
                .rPress()
                .disabled(lifted)
                .accessibilityElement(children: .combine)
                .accessibilityLabel(spoken)
                .accessibilityHint("opens the goal")
                .accessibilityHidden(lifted)
                .accessibilityIdentifier("goals.morphCard")
        } else {
            card
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(spoken)
        }
    }

    private var spoken: String {
        "\(goal.title). \(weeks.countLine). \(weeks.spokenCounts)"
    }

    private func lift() {
        open?(GoalMorphModel.Opened(
            goal: goal,
            weeks: weeks,
            slot: measures.frame,
            headHeight: headHeight,
            trendHeight: measures.trendHeight
        ))
    }

    private var card: some View {
        GoalMorphCardSize(headHeight: headHeight) {
            GeometryReader { proxy in
                let layout = GoalMorphLayout(
                    cardWidth: proxy.size.width,
                    page: .zero,
                    pageTop: 0,
                    headHeight: headHeight,
                    trendHeight: 0
                )
                GoalMorphFace(title: goal.title, weeks: weeks, layout: layout) { headHeight = $0 }
                    .opacity(lifted ? 0 : 1)
            }
        }
        .background {
            if lifted {
                // the grey slot the card left, and comes home to
                RShape.rect(RDimension.radiusCard).fill(RColor.surfaceWash)
            } else {
                // the card's depth is drawn behind its content, so only the card casts a shadow
                Color.clear.rRaised()
            }
        }
        // Retro's line as the page will set it (the page's column is as wide as this card), measured ahead of the tap
        .background {
            Text(goal.line)
                .rText(.retroReading)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .hidden()
                .accessibilityHidden(true)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { measures.trendHeight = $0 }
        }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
            measures.frame = frame
            moved?(frame)
        }
        .contentShape(RShape.rect(RDimension.radiusCard))
    }
}
