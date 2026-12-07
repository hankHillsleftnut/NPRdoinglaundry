//
//  RGuessLook.swift
//  O1 (7 Dec): the guess card. A (the dashed guess everywhere) was graded 8 (N28) and is the app's card now; a
//  Debug launch can still ask for today's three cards or B (`-DemoGuess today|B`) to compare. Also the numbers
//  and the type the one shared card (RGuessOne.swift) runs on.
//
import SwiftUI

/// O1: which guess card the three places draw. A everywhere; `-DemoGuess today|B` in Debug, to compare.
enum RGuessLook: String, CaseIterable {
    /// Today: the dashed RGuessCard on the journal, the grey GoalGuessCard on the goals tab and a goal's page.
    case today
    /// O1 A: the dashed guess everywhere; yes closes the dash, not quite folds it shut.
    case dashed = "A"
    /// O1 B: one paper card you keep or throw.
    case paper = "B"

    static let flag = "-DemoGuess"

    /// Read once from the launch arguments. A release build always draws A.
    static let current: RGuessLook = {
        #if DEBUG
        return read(ProcessInfo.processInfo.arguments)
        #else
        return .dashed
        #endif
    }()

    /// The look the arguments ask for; a missing or unknown value is A, the picked card.
    static func read(_ arguments: [String]) -> RGuessLook {
        guard let index = arguments.firstIndex(of: flag), index + 1 < arguments.count else { return .dashed }
        let value = arguments[index + 1]
        return allCases.first { $0.rawValue.caseInsensitiveCompare(value) == .orderedSame } ?? .dashed
    }

    /// A and B draw the one shared card; today keeps its three.
    var isOne: Bool {
        self != .today
    }
}

/// The numbers O1 runs on (batch4-7dec/O/NOTES.md §4). O: ours, already built or picked. D: designed this round.
enum RGuessRule {
    /// O: the card's padding, 16 above and below, 20 at the sides (GO's compact card).
    static let padV = RDimension.space4
    static let padH = RDimension.space5
    /// O: the question to its answers (item, 12), and between the two pills (pair, 8).
    static let gap = RDimension.space3
    static let pair = RDimension.space2
    /// O: the question's line, 22 at Hedvig 17.
    static let askLine: CGFloat = 22
    /// O: the swap of the answers for "kept": out over fast, in over fast after this pause (T1's swap).
    static let swapPause = 0.05
    /// D (A, yes): the dash's gap closes over motion.duration.slow (280 ms).
    static let dashClose = RNumber.motionDurationSlow
    /// D (A): under this gap (pt) the edge is drawn as one whole line, so no hairline breaks flicker at the end.
    static let dashShut: CGFloat = 0.02
    /// D (A, not quite): the folding card's words blur out to this radius as it closes.
    static let foldBlur: CGFloat = 8
    /// O (B, yes): the whole card takes the press (motion.scale.press), then snaps back on settle.
    static let snapPress = CGFloat(RNumber.motionScalePress)
    /// O (B, not quite): the lift before the throw (V4Throw's 1.01), reached over motion.duration.fast.
    static let lift: CGFloat = 1.01
    /// O (B, not quite, tapped): the flight, down 420 and 36 across, leaning 7 degrees, folding to 0.62.
    static let fall: CGFloat = 420
    static let drift: CGFloat = 36
    static let lean = 7.0
    static let fold: CGFloat = 0.62
    /// O (B): it fades over the last 200 pt of the fall, from 180 pt down.
    static let fadeFrom: CGFloat = 180
    static let fadeSpan: CGFloat = 200
    /// D (B, held): holding this long (s) lifts the card; it then follows the finger 1:1.
    static let hold = 0.25
    /// D (B, held): the lean while carried, degrees per point (sideways counts whole, downward half).
    static let leanPerPoint = 0.04
    /// O (B, held): let go past 140 pt, counting 0.166 s of the finger's speed, and it is thrown (GO's commit).
    static let commit: CGFloat = 140
    static let projection: CGFloat = 0.166
    /// D (B): the "a guess" ring, the guess icon's own ring at 12: a 1.2 line, dashes 2.2 and 1.6, a 2.6 dot.
    static let ring: CGFloat = 12
    static let ringLine: CGFloat = 1.2
    static let ringDash: [CGFloat] = [2.2, 1.6]
    static let ringDot: CGFloat = 2.6

    /// B, held: whether letting go here throws the card. Down only: a sideways throw would fight the canvas.
    static func commits(translation t: CGSize, velocity v: CGSize) -> Bool {
        let x = t.width + v.width * projection
        let y = t.height + v.height * projection
        return y > 0 && max(hypot(t.width, t.height), hypot(x, y)) >= commit
    }

    /// B, held: the lean under the finger, like paper carried by one corner.
    static func carriedLean(_ t: CGSize) -> Double {
        leanPerPoint * Double(t.width + t.height / 2)
    }
}

extension RTextStyle {
    /// O1: the guess's question in the reading face (Hedvig 17 / 22), 1 or 2 lines.
    static let guessAsk = RTextStyle(
        family: .reading(opticalSize: RDimension.fontSizeBody),
        size: RDimension.fontSizeBody,
        weight: .regular,
        tracking: RTextStyle.retroReading.tracking,
        leading: RGuessRule.askLine / RDimension.fontSizeBody,
        relativeTo: .body
    )
}
