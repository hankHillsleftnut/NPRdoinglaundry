//
//  GoalMorphLook.swift
//  Goals B, "slide then rise" (founder's pick N24; N4.6: "i like the goals card that has a grid not a line"): the
//  goal card keeps the four-week grid, and on a tap the card lifts into the goal's page while the grid becomes the
//  bar row. Each week narrows sideways into its own quarter of the row, staying on its own line, then each day drops
//  onto the base and grows into its bar, oldest to today. Chosen only by `-DemoGoalMorph today|B` in a debug build
//  (default today, until it is graded; a release build is always today).
//  interaction-canvas/batch3-7dec/GO/NOTES.md §3 to §5 and its proto/scene.js (`morph`, option B); round 3 is
//  batch2-7dec/GO/NOTES.md. Kinds: M measured, O ours (round 2 and 3), D designed (round 4).
//
import SwiftUI

enum GoalMorphLook: String, CaseIterable {
    /// Today: the ring card pushes GL-2 on the stack.
    case today
    /// B: the card lifts out of its slot into the page and the grid becomes the bar row, slide then rise.
    case slideThenRise = "B"

    static let flag = "-DemoGoalMorph"

    static let current = read(ProcessInfo.processInfo.arguments)

    /// The look a launch asked for; anything missing or unknown is today, and so is every release build.
    static func read(_ args: [String]) -> GoalMorphLook {
        #if DEBUG
        guard let index = args.firstIndex(of: flag), index + 1 < args.count else { return .today }
        let asked = args[index + 1].lowercased()
        return allCases.first { $0.rawValue.lowercased() == asked } ?? .today
        #else
        return .today
        #endif
    }

    var isMorph: Bool {
        self == .slideThenRise
    }
}

/// Every number of the B morph, each with its kind and source. Springs are (response, damping).
enum GoalMorphSpec {

    // MARK: springs

    /// The lift, card to page: 0.40 · 1.0 (O, round 2 container C; NOTES "what stays", scene.js SP.open).
    static let lift = Spring(response: 0.40, dampingRatio: 1.0) // literal-ok: NOTES "what stays" Container
    /// The weeks narrowing sideways, `q1`: 0.26 · 1.0 (D, NOTES §5 beat 2; scene.js B1.r).
    static let narrow = Spring(response: 0.26, dampingRatio: 1.0) // literal-ok: NOTES §5 beat 2
    /// A day dropping onto the base, `q2`: 0.30 · 1.0 (D, NOTES §5 beat 3; scene.js B1.dropR).
    static let drop = Spring(response: 0.30, dampingRatio: 1.0) // literal-ok: NOTES §5 beat 3
    /// A day growing into its bar, `g`: rise's 0.42 · 0.62 (O, NOTES §3 row 6; scene.js SP.rise).
    static let rise = Spring(response: 0.42, dampingRatio: riseDamping) // literal-ok: NOTES §3 row 6
    static let riseDamping = 0.62 // literal-ok: NOTES §3 row 6
    /// The way home, the card's place: 0.55 · 0.84 from the finger's speed (O; the same pair as RMotion.throwFlight).
    static let flight = Spring(response: 0.55, dampingRatio: 0.84) // literal-ok: NOTES "what stays" Throw home
    /// The way home, the card's shape (`k`): 0.38 · 1.0 (O; the same pair as RMotion.throwShrink).
    static let shrink = Spring(response: 0.38, dampingRatio: 1.0) // literal-ok: NOTES "what stays" Throw home
    /// A pull let go short: back to the page on 0.34 · 0.85 (O; the same pair as RMotion.throwCancel).
    static let cancel = Spring(response: 0.34, dampingRatio: 0.85) // literal-ok: batch2 NOTES Throw home, cancel
    /// The press coming back off the card after the tap: 0.25 · 0.82 (O, NOTES §5 beat 0; RMotion.snappy's pair).
    static let pressBack = Spring(response: 0.25, dampingRatio: 0.82) // literal-ok: NOTES §5 beat 0

    // MARK: clocks (seconds)

    /// Each day starts 12 ms after the one before it, oldest first (O, NOTES §3 row 6; scene.js M.riseStep).
    static let dayStep = 0.012 // literal-ok: NOTES §3 row 6
    /// The first day drops 160 ms after the tap (D, NOTES §5 beat 3; scene.js B1.drop).
    static let dropLead = 0.16 // literal-ok: NOTES §5 beat 3
    /// The weekday letters go in 120 ms from the tap (D, NOTES §5 beat 1).
    static let lettersOut = 0.12 // literal-ok: NOTES §5 beat 1
    /// The week dates under the bars come in from +100 ms over 160 ms (O, NOTES §5 beat 4; scene.js M.graphAt, M.datesIn).
    static let datesLead = 0.10 // literal-ok: NOTES §5 beat 4
    static let datesIn = 0.16 // literal-ok: NOTES §5 beat 4
    /// The page is settled this long after the tap: NOTES §3 row 8 films +550 to +700 ms; ours adds the last day's
    /// own start (27 steps) and a margin, so the clock only stops on a still frame (O).
    static let openSettle = 1.4 // literal-ok: NOTES §3 row 8 plus margin
    /// The card is home and still this long after it is let go (O: 0.55 · 0.84 is under a quarter point by then).
    static let homeSettle = 0.9 // literal-ok: ours, from the flight spring's envelope
    /// The page lands 0.40 s after the tap (the lift's response): the soft tap (D, NOTES §5 beat 1).
    static let landing = 0.40 // literal-ok: NOTES §5 beat 1

    // MARK: the way home (functions of m)

    /// The bars sink back to their week lines while m runs 1 to 0.45 (D, NOTES §5 beat 6; scene.js `home`).
    static let sinkEnd = 0.45 // literal-ok: NOTES §5 beat 6
    /// The weeks widen into the grid while m runs 0.55 to 0; the halves overlap 10 % and ease (D, NOTES §8).
    static let widenStart = 0.55 // literal-ok: NOTES §5 beat 6
    /// The letters come back over the last 0.3 of m (D, scene.js `la`).
    static let lettersBack = 0.3 // literal-ok: scene.js morph, la

    // MARK: the throw (round 2, MOTION-STANDARD §7)

    /// The page folds toward the card's shape with distance: 0.42 at 300 pt (O).
    static let fold = 0.42 // literal-ok: NOTES "what stays" Throw home
    static let foldDistance: CGFloat = 300 // literal-ok: NOTES "what stays" Throw home
    /// It tips up to 6 degrees with the pull (O, scene.js M.tilt).
    static let tilt = 6.0 // literal-ok: scene.js M.tilt
    /// It goes home past 140 pt of finger plus 0.166 s of its speed (O).
    static let commitDistance: CGFloat = 140 // literal-ok: NOTES "what stays" Throw home
    static let commitGlide = 0.166 // literal-ok: NOTES "what stays" Throw home
    /// A pull starts after this much travel, so a tap on the bar stays a tap (O).
    static let pullSlop: CGFloat = 8 // literal-ok: ours, the house drag slop

    // MARK: the graph (round 2 and 3)

    /// Bars are 8 wide (O, NOTES "what stays" Page; scene.js BW). The narrowed day is an 8 by 8 square (D, TILE).
    static let barWidth: CGFloat = 8 // literal-ok: NOTES "what stays" Page
    /// Bars are 12 to 96 tall in a 112 area; an empty day is a 4 pt stub (O; scene.js BMIN, BMAX, BA).
    static let barMin: CGFloat = 12 // literal-ok: NOTES "what stays" Page
    static let barMax: CGFloat = 96 // literal-ok: NOTES "what stays" Page
    static let barArea: CGFloat = 112 // literal-ok: scene.js BA
    static let barStub: CGFloat = 4 // literal-ok: NOTES "what stays" Page
    /// A bar's corner (O, scene.js r1).
    static let barRadius: CGFloat = 3 // literal-ok: scene.js morph, r1
    /// No bar passes its true height by more than 1.5 pt: rise's bounce is kept but scaled (D, NOTES §3 row 3).
    static let overshootCap: CGFloat = 1.5 // literal-ok: NOTES §3 row 3
    /// The row holds 28 slots, so 27 pitches across the column (O, scene.js `pb`).
    static let pitches = CGFloat(GoalWeeks.length - 1)
    /// The week dates' line under the bars (O, scene.js FIG: Geist 11 on a 14 line).
    static let dateRow: CGFloat = 14 // literal-ok: scene.js FIG

    // MARK: the words on the way (functions of k)

    /// Retro's line and the dates are in by k 0.55 (O, scene.js `a`).
    static let wordsBy = 0.55 // literal-ok: scene.js liftFrame, a
    /// The sections and the bar are in by k 0.3 (O, scene.js `a2`).
    static let sectionsBy = 0.3 // literal-ok: scene.js liftFrame, a2
    /// Retro's line waits until the top week is 4 clear of it, then sharpens in over 12 (D, NOTES §3 row 5).
    static let wordsClear: CGFloat = 4 // literal-ok: NOTES §3 row 5
    static let wordsRamp: CGFloat = 12 // literal-ok: NOTES §3 row 5
    /// The words settle up into place: Retro's line by 8, the sections by 12 (O, scene.js liftFrame).
    static let wordsRise: CGFloat = 8 // literal-ok: scene.js liftFrame
    static let sectionsRise: CGFloat = 12 // literal-ok: scene.js liftFrame
    /// The corner reaches the card's by k 1/1.6, and the raised paper is whole by k 1/1.5 (O, scene.js `rad`, `sh`).
    static let cornerBy = 1.6 // literal-ok: scene.js liftFrame, rad
    static let paperBy = 1.5 // literal-ok: scene.js liftFrame, sh
    /// The paper's shadow is whole once the page is 40 pt off its place (O, scene.js `away`).
    static let awayDistance: CGFloat = 40 // literal-ok: scene.js liftFrame, away

    // MARK: the card (as built, U1, F536)

    /// The card's padding: 20 at the sides, 16 over and under (as GoalRingCard).
    static let padX = RDimension.space5
    static let padY = RDimension.space4
    /// Name to count line: inside, 4. Words to grid, words to Retro's line: item, 12 (NOTES §5; SPACING levels).
    static let headInside = RDimension.space1
    static let headGap = RDimension.space3
    /// Retro's line to the graph, the graph to the sections: section, 40.
    static let section = RDimension.space10
    /// The bars to their dates: pair, 8.
    static let datesGap = RDimension.space2
    /// The weekday letters' row: the letter's own size on a line of 1 (F536).
    static let letterRow = RDimension.fontSizeXs
    static let dayGap = RDimension.sizeGoalDayGap
    /// A day tile's corner at rest: the card's own radius.small. NOTES says 7 in flight and 6 at rest; the built
    /// card is 6, so the lift starts from exactly what is on screen.
    static let tileRadius = RDimension.radiusSmall
}
