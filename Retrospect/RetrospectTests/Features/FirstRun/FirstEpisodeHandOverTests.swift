@testable import Retrospect
import SwiftUI
import Testing

/// Change 49 (F154, F223), redone for F276 (change 5, pick 49-D): the first episode's sheet collapses up into the
/// paywall's mini player in one continuous move, pulling the paywall up behind it; no cut, no flash.
@MainActor
struct FirstEpisodeHandOverTests {
    private let sheet = CGRect(x: 0, y: -14, width: 402, height: 874 - 62 + 14)
    private let mini = CGRect(x: 24, y: 8, width: 354, height: 64)

    @Test("the collapse is the sheet's spring, slower, with no overshoot")
    func spring() {
        #expect(FirstEpisodeHandOver.collapseResponse > RNumber.motionSpringSheetResponse)
        #expect(FirstEpisodeHandOver.collapseDamping == 1)
    }

    @Test("the sheet's frame runs from the whole sheet to the mini player's, never past either end")
    func frame() {
        #expect(FirstEpisodeHandOver.frame(from: sheet, to: mini, progress: 0) == sheet)
        #expect(FirstEpisodeHandOver.frame(from: sheet, to: mini, progress: 1) == mini)
        #expect(FirstEpisodeHandOver.frame(from: sheet, to: mini, progress: 1.2) == mini)
        let half = FirstEpisodeHandOver.frame(from: sheet, to: mini, progress: 0.5)
        #expect(half.height < sheet.height && half.height > mini.height)
        #expect(half.minY > sheet.minY && half.minY < mini.minY)
    }

    @Test("the paywall starts with its mini player at the sheet's foot and rides up with it")
    func rise() {
        let rise = FirstEpisodeHandOver.rise(sheet: sheet, mini: mini)
        #expect(abs(mini.maxY + rise - sheet.maxY) < 0.01)
        // at every point of the move, the mini player sits at the foot of the shrinking sheet
        for step in 0 ... 10 {
            let p = CGFloat(step) / 10
            let card = FirstEpisodeHandOver.frame(from: sheet, to: mini, progress: p)
            #expect(abs(mini.maxY + (1 - p) * rise - card.maxY) < 0.01, "at \(p)")
        }
    }

    @Test("no flash: the words go first, the surface fades into the mini player only at the end, and something always shows")
    func noFlash() {
        #expect(FirstEpisodeHandOver.wordsOpacity(0) == 1)
        #expect(FirstEpisodeHandOver.wordsOpacity(FirstEpisodeHandOver.wordsGone) == 0)
        #expect(FirstEpisodeHandOver.surfaceOpacity(0) == 1)
        #expect(FirstEpisodeHandOver.surfaceOpacity(FirstEpisodeHandOver.surfaceFadeFrom) == 1)
        #expect(FirstEpisodeHandOver.surfaceOpacity(1) == 0)
        // the surface only starts to go once the words have gone, and once the card is nearly the mini player
        #expect(FirstEpisodeHandOver.wordsGone < FirstEpisodeHandOver.surfaceFadeFrom)
    }

    @Test("the corners ease from the sheet's to the mini player's pill")
    func corners() {
        let start = FirstEpisodeHandOver.corners(progress: 0, miniHeight: 64)
        let end = FirstEpisodeHandOver.corners(progress: 1, miniHeight: 64)
        #expect(start.top == RDimension.radiusSheet && start.bottom == 0)
        #expect(end.top == 32 && end.bottom == 32)
    }

    @Test("the full sheet rises under the status bar as the player sheet draws it, and runs to the screen's foot")
    func sheetFrame() {
        let frame = FirstEpisodeHandOver.sheetFrame(size: CGSize(width: 402, height: 778), insets: EdgeInsets(top: 62, leading: 0, bottom: 34, trailing: 0))
        #expect(abs(frame.minY - -(62 - RDimension.space12)) < 0.01)
        #expect(abs(frame.maxY - (778 + 34)) < 0.01)
    }
}
