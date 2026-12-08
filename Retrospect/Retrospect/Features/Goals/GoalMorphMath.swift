//
//  GoalMorphMath.swift
//  Goals B, "slide then rise": the pure parts. Where each day is and how big, from four shared values (NOTES §5):
//  `k` the card (1) to the page (0); `q1` the weeks narrowing; `q2` and `g` a day's drop and growth; `m` the way
//  home, a pure function of how far home the card is, so the morph reverses exactly and has no clock of its own.
//  Nothing here reads a clock or the screen: the model gives the time, the view gives the sizes.
//
import SwiftUI

enum GoalMorphMath {
    static func clamp(_ value: Double, _ low: Double = 0, _ high: Double = 1) -> Double {
        min(max(value, low), high)
    }

    static func lerp(_ from: CGFloat, _ to: CGFloat, _ progress: Double) -> CGFloat {
        from + (to - from) * CGFloat(progress)
    }

    /// 0 to 1 with no corner at either end (scene.js `ss`).
    static func smooth(_ value: Double) -> Double {
        let x = clamp(value)
        return x * x * (3 - 2 * x) // literal-ok: smoothstep
    }

    /// A spring's travel from 0 toward 1, `time` seconds after it starts; 0 before it starts.
    static func travel(_ spring: Spring, _ time: Double) -> Double {
        guard time > 0 else { return 0 }
        guard time.isFinite else { return 1 }
        return spring.value(target: 1.0, initialVelocity: 0.0, time: time)
    }

    /// From `from` toward `to`, started at `velocity` (per second), `time` seconds in.
    static func fly(_ spring: Spring, from: CGFloat, to: CGFloat, velocity: CGFloat, time: Double) -> CGFloat {
        guard time > 0 else { return from }
        return from + CGFloat(spring.value(target: Double(to - from), initialVelocity: Double(velocity), time: time))
    }

    // MARK: the order

    /// When day `index` starts to drop and rise, in seconds from the tap: 160 ms, then 12 ms a day, oldest first.
    static func dayDelay(_ index: Int) -> Double {
        GoalMorphSpec.dropLead + GoalMorphSpec.dayStep * Double(index)
    }

    /// One day's three values.
    struct Day: Equatable {
        /// The week narrowing: the day slides to its slot's x and shrinks to a bar-wide square on its week's line.
        var narrow: Double
        /// The day dropping from its week's line onto the base.
        var drop: Double
        /// The day growing into its bar; it may pass 1 (rise's bounce).
        var grow: Double
    }

    /// Day `index`, `openElapsed` seconds after the tap, with the way home at `m` (1 on the page, 0 at the card).
    /// On the way out m is 1 and the springs run on their clocks. On the way home the clocks are frozen where the
    /// card was let go, and m alone drives it: the bars sink (m 1 to 0.45), then the weeks widen (m 0.55 to 0).
    static func day(_ index: Int, openElapsed: Double, m: Double) -> Day {
        let since = openElapsed - dayDelay(index)
        let sink = smooth((m - GoalMorphSpec.sinkEnd) / (1 - GoalMorphSpec.sinkEnd))
        let widen = smooth(m / GoalMorphSpec.widenStart)
        return Day(
            narrow: travel(GoalMorphSpec.narrow, openElapsed) * widen,
            drop: travel(GoalMorphSpec.drop, since) * sink,
            grow: travel(GoalMorphSpec.rise, since) * sink
        )
    }

    /// The way home: 1 where the card was let go (`kRelease`), 0 at the card. m = (1 - k) / (1 - k at release).
    static func reversal(k: Double, kRelease: Double) -> Double {
        guard kRelease < 1 else { return 0 }
        return clamp((1 - k) / (1 - kRelease))
    }

    /// How far the page has folded toward the card's shape under a pull of `distance`: 0.42 at 300 pt, no further.
    static func fold(distance: CGFloat) -> Double {
        GoalMorphSpec.fold * clamp(Double(distance / GoalMorphSpec.foldDistance))
    }

    /// A pull let go: home once the finger's travel plus 0.166 s of its speed passes 140 pt.
    static func goesHome(translation: CGSize, velocity: CGSize) -> Bool {
        let glide = CGFloat(GoalMorphSpec.commitGlide)
        let reach = hypot(translation.width + velocity.width * glide, translation.height + velocity.height * glide)
        return reach > GoalMorphSpec.commitDistance
    }

    // MARK: heights

    /// Rise's first overshoot as a share of the travel (8.3 % at 0.62).
    static let risePeak: Double = {
        let damping = GoalMorphSpec.riseDamping
        return exp(-Double.pi * damping / (1 - damping * damping).squareRoot())
    }()

    /// A height on rise's spring, the bounce kept but scaled so it never passes `to` by more than the cap (1.5 pt).
    static func height(from: CGFloat, to: CGFloat, grow: Double) -> CGFloat {
        guard grow > 1 else { return lerp(from, to, grow) }
        let travel = to - from
        let peak = CGFloat(risePeak) * abs(travel)
        let scale = peak > GoalMorphSpec.overshootCap ? GoalMorphSpec.overshootCap / peak : 1
        return to + CGFloat(grow - 1) * travel * scale
    }

    /// A day's bar at its true height: a 4 pt stub for nothing, else 12 to 96 by how often the goal came up
    /// (once, twice, three times or more). The prototype's heights are a made-up "effort"; the app has the level.
    static func barHeight(level: Int) -> CGFloat {
        guard level > 0 else { return GoalMorphSpec.barStub }
        let share = Double(min(level, GoalWeeks.topLevel)) / Double(GoalWeeks.topLevel)
        return lerp(GoalMorphSpec.barMin, GoalMorphSpec.barMax, share)
    }
}

/// Where everything sits, in the lifted card's own space (its top left corner), for any `k`. The card at rest is
/// k 1; the page is k 0. Sizes come from the screen and from the words as measured on the resting card.
struct GoalMorphLayout: Equatable {
    /// The resting card's width (the page's column is the same width: both sit 24 from the screen's edges).
    var cardWidth: CGFloat
    /// The whole page.
    var page: CGSize
    /// Where the goal's name rests on the page, from the page's top.
    var pageTop: CGFloat
    /// The page's side margin.
    var pageMargin: CGFloat = RDimension.spaceScreenMargin
    /// The name and count line, as measured.
    var headHeight: CGFloat
    /// Retro's line, as measured at the page's column width.
    var trendHeight: CGFloat
    /// How far the page was scrolled when it was let go: the words fly home from where they were.
    var scroll: CGFloat = 0

    /// The width the card's words and grid have inside its padding.
    var innerWidth: CGFloat {
        cardWidth - 2 * GoalMorphSpec.padX
    }

    /// The page's column.
    var pageColumn: CGFloat {
        page.width - 2 * pageMargin
    }

    /// A day's side in a grid `width` wide.
    static func cell(in width: CGFloat) -> CGFloat {
        (width - 6 * GoalMorphSpec.dayGap) / 7 // literal-ok: seven days, six gaps
    }

    /// The four weeks' height at rest: the letters, then four rows with one gap between and above.
    var gridHeight: CGFloat {
        let rows = CGFloat(GoalWeeks.weekCount)
        return GoalMorphSpec.letterRow + rows * (Self.cell(in: innerWidth) + GoalMorphSpec.dayGap)
    }

    /// The grid's top under the words.
    var gridTop: CGFloat {
        headHeight + GoalMorphSpec.headGap
    }

    /// The resting card's height.
    var cardHeight: CGFloat {
        2 * GoalMorphSpec.padY + gridTop + gridHeight
    }

    /// the page, from the name's top
    var trendTop: CGFloat {
        headHeight + GoalMorphSpec.headGap
    }

    var graphTop: CGFloat {
        trendTop + trendHeight + GoalMorphSpec.section
    }

    var base: CGFloat {
        graphTop + GoalMorphSpec.barArea
    }

    var datesTop: CGFloat {
        base + GoalMorphSpec.datesGap
    }

    var sectionsTop: CGFloat {
        datesTop + GoalMorphSpec.dateRow + GoalMorphSpec.section
    }

    /// The lifted card's size at `k`.
    func size(k: Double) -> CGSize {
        CGSize(width: GoalMorphMath.lerp(page.width, cardWidth, k), height: GoalMorphMath.lerp(page.height, cardHeight, k))
    }

    /// Where the name's top left is at `k`, in the scrolling content (the scroll offset is taken back out by k 1).
    func origin(k: Double) -> CGPoint {
        CGPoint(
            x: GoalMorphMath.lerp(pageMargin, GoalMorphSpec.padX, k),
            y: GoalMorphMath.lerp(pageTop, GoalMorphSpec.padY + scroll, k)
        )
    }

    /// The width the days are laid across at `k`: the page's column, or the card's inside.
    func column(k: Double) -> CGFloat {
        GoalMorphMath.lerp(pageColumn, innerWidth, k)
    }

    /// One weekday letter's place over the grid at `k`.
    func letter(_ column: Int, k: Double) -> CGRect {
        let origin = origin(k: k)
        let cell = Self.cell(in: self.column(k: k))
        return CGRect(
            x: origin.x + CGFloat(column) * (cell + GoalMorphSpec.dayGap),
            y: origin.y + gridTop,
            width: cell,
            height: GoalMorphSpec.letterRow
        )
    }

    /// A day on its way, and its corner.
    struct Tile: Equatable {
        var rect: CGRect
        var radius: CGFloat
    }

    /// Day `index` (0 the oldest slot) at `k`, with its three values. At rest it is its square in the grid; on the
    /// page it is its bar. First it slides along its own week's line to its slot's x and narrows to a bar-wide
    /// square (rows can't touch); then it only moves straight down and grows (columns can't touch).
    func tile(_ index: Int, level: Int, k: Double, day: GoalMorphMath.Day) -> Tile {
        let origin = origin(k: k)
        let width = column(k: k)
        let cell = Self.cell(in: width)
        let pitch = cell + GoalMorphSpec.dayGap
        let row = CGFloat(index / 7), col = CGFloat(index % 7) // literal-ok: seven days a week
        // the square in the grid
        let gridX = origin.x + col * pitch
        let gridBottom = origin.y + gridTop + GoalMorphSpec.letterRow + GoalMorphSpec.dayGap + row * pitch + cell
        // the bar in the row
        let barX = origin.x + CGFloat(index) * (width - GoalMorphSpec.barWidth) / GoalMorphSpec.pitches
        let barBottom = origin.y + base
        let x = GoalMorphMath.lerp(gridX, barX, day.narrow)
        // the square narrows about its own centre, so the week stays on its line
        let side = GoalMorphMath.lerp(cell, GoalMorphSpec.barWidth, day.narrow)
        let centre = gridBottom - cell / 2
        let bottom = GoalMorphMath.lerp(centre + side / 2, barBottom, day.drop)
        let w = side
        let h = max(GoalMorphMath.height(from: side, to: GoalMorphMath.barHeight(level: level), grow: day.grow), 0)
        let radius = min(GoalMorphMath.lerp(GoalMorphSpec.tileRadius, GoalMorphSpec.barRadius, day.narrow), h / 2, w / 2)
        return Tile(rect: CGRect(x: x, y: bottom - h, width: w, height: h), radius: radius)
    }

    /// Where a week's first date sits under the bars at `k`.
    func date(_ index: Int, k: Double) -> CGPoint {
        let origin = origin(k: k)
        return CGPoint(
            x: origin.x + CGFloat(index) * (column(k: k) - GoalMorphSpec.barWidth) / GoalMorphSpec.pitches,
            y: origin.y + datesTop
        )
    }
}

extension GoalWeeks {
    /// How often the goal came up on day `index`; nil for a day that draws nothing (before the goal, after today).
    func level(_ index: Int) -> Int? {
        guard days.indices.contains(index), case let .level(level) = days[index] else { return nil }
        return level
    }

    /// The days the goal came up in week `week` (0 the oldest of the four).
    func activeDays(week: Int) -> Int {
        let start = week * 7 // literal-ok: seven days a week
        guard start >= 0, start + 7 <= days.count else { return 0 }
        return days[start ..< start + 7].count(where: \.isActive)
    }

    /// The card's one line of where you are: numbers, said plainly (NOTES "what stays", Card words).
    var countLine: String {
        guard activeDays > 0 else { return "nothing yet · listening for it" }
        let thisWeek = activeDays(week: Self.weekCount - 1)
        let lastWeek = activeDays(week: Self.weekCount - 2)
        return "\(thisWeek == 1 ? "1 day" : "\(thisWeek) days") so far this week · \(lastWeek) last week"
    }

    /// What VoiceOver says for the four weeks, as the grid or as the bars: the days' counts, week by week.
    var spokenCounts: String {
        guard activeDays > 0 else { return "the last four weeks: nothing yet" }
        let names = ["three weeks ago", "two weeks ago", "last week", "this week so far"]
        let parts = (0 ..< Self.weekCount).map { week -> String in
            let count = activeDays(week: week)
            return "\(names[week]), \(count == 1 ? "1 day" : "\(count) days")"
        }
        return "the last four weeks: " + parts.joined(separator: "; ")
    }
}
